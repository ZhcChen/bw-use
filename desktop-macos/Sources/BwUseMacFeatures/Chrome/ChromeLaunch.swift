import Darwin
import Foundation

/// 本机 Chrome 安装。
public struct ChromeInstallation: Equatable, Sendable {
    /// 环境变量指定 Chrome 可执行文件（测试用假 Chrome）。
    public static let executableEnvironmentKey = "BW_USE_CHROME_EXECUTABLE"

    public let executableURL: URL

    public init(executableURL: URL) {
        self.executableURL = executableURL
    }

    /// 设置页选择的 Chrome 应用（UserDefaults，正式版与开发版各自独立）。
    public static let appPathDefaultsKey = "chromeAppPath"

    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        configuredAppPath: String? = UserDefaults.standard.string(forKey: appPathDefaultsKey)
    ) -> ChromeInstallation {
        if let path = environment[executableEnvironmentKey], !path.isEmpty {
            return ChromeInstallation(executableURL: URL(fileURLWithPath: path))
        }
        let app = configuredAppPath.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? ChromeLocator.defaultAppURL
        return ChromeInstallation(app: app)
    }

    /// 由 `.app` 包得到可执行文件（读 Info.plist 的 CFBundleExecutable）。
    public init(app: URL) {
        let plist = (try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let name = plist?["CFBundleExecutable"] as? String ?? "Google Chrome"
        self.init(executableURL: app.appendingPathComponent("Contents/MacOS/\(name)"))
    }

    /// 可执行文件所在的 `.app` 包。
    public var appURL: URL {
        executableURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    public var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: executableURL.path) }
}

/// 拼装 Chrome 启动参数（纯函数，便于测试）。
public enum ChromeArguments {
    /// - Parameters:
    ///   - proxyServer: `--proxy-server` 的值；带认证的代理传本地转发地址。
    ///   - remoteDebuggingPipe: 开启调试管道（第二期指纹注入用）。
    public static func make(
        profile: BrowserProfile,
        userDataDirectory: URL,
        proxyServer: String?,
        remoteDebuggingPipe: Bool = false,
        startURLs: [String] = []
    ) -> [String] {
        var args = [
            "\(ChromeProcessMatcher.userDataDirFlag)\(userDataDirectory.standardizedFileURL.path)",
            // 不碰系统钥匙串：Cookie 用固定密钥加密，与旧版一致，导入的登录状态可继续使用
            "--use-mock-keychain",
            "--password-store=basic",
            "--no-first-run",
            "--no-default-browser-check",
            "--lang=\(profile.language)",
            "--accept-lang=\(acceptLanguage(profile.language))",
            "--disable-background-timer-throttling",
            "--disable-backgrounding-occluded-windows",
            "--disable-renderer-backgrounding",
        ]
        if let fingerprint = profile.fingerprint {
            args.append("--user-agent=\(fingerprint.userAgent)")
            switch fingerprint.webrtcPolicy {
            case .disable: args.append("--force-webrtc-ip-handling-policy=disable_non_proxied_udp")
            case .publicOnly: args.append("--force-webrtc-ip-handling-policy=default_public_interface_only")
            case .default: break
            }
        }
        if profile.disableCors {
            args += ["--disable-web-security", "--disable-site-isolation-trials"]
        }
        if let proxyServer {
            args += ["--proxy-server=\(proxyServer)", "--proxy-bypass-list=<-loopback>"]
        }
        if remoteDebuggingPipe {
            // 不自动打开窗口与恢复标签页：等指纹注入就位后，由注入器经调试管道打开窗口与上次的标签页
            args += ["--remote-debugging-pipe", "--no-startup-window"]
            return args
        }
        return args + ["--restore-last-session"] + startURLs
    }

    /// 不需要本地转发时直接给 Chrome 的代理地址；需要认证的返回 nil。
    public static func directProxyServer(_ proxy: ProxyConfig) -> String? {
        guard !proxy.hasAuth else { return nil }
        return "\(proxy.scheme.rawValue)://\(proxy.endpoint)"
    }

    /// `zh-CN` → `zh-CN,zh`；`en` → `en`。
    static func acceptLanguage(_ language: String) -> String {
        let base = language.split(separator: "-").first.map(String.init) ?? language
        return base == language ? language : "\(language),\(base)"
    }
}

/// 用 posix_spawn 启动子进程：只继承指定的文件描述符（其余全部关闭），可以额外传入管道（调试管道用 3、4 号）。
public enum ChildProcess {
    public struct Spawned: Sendable {
        public let pid: pid_t
    }

    /// - Parameters:
    ///   - logURL: 标准输出与标准错误写入的文件（截断重写）；Chrome 输出很多，不读走会卡住，所以直接写文件。
    ///   - extraDescriptors: (子进程里的 fd, 父进程里的 fd)。
    ///   - onExit: 子进程退出后回调（在后台队列），参数为退出码或信号号的负数。
    public static func spawn(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        logURL: URL,
        extraDescriptors: [(child: Int32, parent: Int32)] = [],
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws -> Spawned {
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let logFD = open(logURL.path, O_WRONLY | O_TRUNC | O_CLOEXEC)
        guard logFD >= 0 else { throw posixError(errno, "无法写入日志文件 \(logURL.path)") }
        defer { close(logFD) }
        let nullFD = open("/dev/null", O_RDONLY | O_CLOEXEC)
        defer { if nullFD >= 0 { close(nullFD) } }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, nullFD, 0)
        posix_spawn_file_actions_adddup2(&actions, logFD, 1)
        posix_spawn_file_actions_adddup2(&actions, logFD, 2)
        for (child, parent) in extraDescriptors {
            posix_spawn_file_actions_adddup2(&actions, parent, child)
        }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // 只继承上面 dup2 过的 fd，避免把应用自己的监听端口、数据库文件句柄泄漏给 Chrome；新进程组，方便整组结束
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv = [executable.path] + arguments
        let envp = environment.map { "\($0.key)=\($0.value)" }
        var pid: pid_t = 0
        let status = withCStrings(argv) { argvPtr in
            withCStrings(envp) { envPtr in
                posix_spawn(&pid, executable.path, &actions, &attributes, argvPtr, envPtr)
            }
        }
        guard status == 0 else { throw posixError(status, "无法启动 \(executable.lastPathComponent)") }

        // 回收子进程，避免留下僵尸进程
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        let reaped = pid
        source.setEventHandler {
            var raw: Int32 = 0
            waitpid(reaped, &raw, 0)
            let code = (raw & 0x7f) == 0 ? (raw >> 8) & 0xff : -(raw & 0x7f)
            onExit(code)
            source.cancel()
        }
        source.resume()
        // 进程可能在注册监听前就已退出：补一次非阻塞回收
        var raw: Int32 = 0
        if waitpid(pid, &raw, WNOHANG) == pid {
            source.cancel()
            let code = (raw & 0x7f) == 0 ? (raw >> 8) & 0xff : -(raw & 0x7f)
            DispatchQueue.global().async { onExit(code) }
        }
        return Spawned(pid: pid)
    }

    static func posixError(_ code: Int32, _ message: String) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "\(message)：\(String(cString: strerror(code)))",
        ])
    }

    private static func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> R) -> R {
        var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
        pointers.append(nil)
        defer { pointers.forEach { free($0) } }
        return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
    }
}
