import Darwin
import Foundation

/// 单个浏览器的运行状态。
public enum BrowserRunState: Equatable, Sendable {
    case launching
    case running(pid: pid_t)
    case stopping
}

public enum BrowserRuntimeError: LocalizedError, Equatable {
    case chromeNotFound(String)
    case alreadyRunning
    case missingFingerprint
    case exitedEarly(code: Int32, logPath: String)
    case proxyBridgeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .chromeNotFound(let path): "找不到 Chrome：\(path)。请先安装 Google Chrome。"
        case .alreadyRunning: "这个浏览器已经在运行"
        case .missingFingerprint: "浏览器还没有指纹，请先打开编辑页保存一次"
        case .exitedEarly(let code, let log): "Chrome 启动后立即退出（\(code)），详情见 \(log)"
        case .proxyBridgeFailed(let message): "代理转发启动失败：\(message)"
        }
    }
}

/// 管理本应用启动的 Chrome：启动、停止、识别运行状态（包括用户直接关闭 Chrome、应用重启后认回仍在运行的浏览器）。
///
/// 运行状态以进程列表为准：主进程参数里带 `--user-data-dir=<profiles>/<id>` 且没有 `--type=`。
@MainActor
public final class BrowserRuntime {
    public private(set) var states: [String: BrowserRunState] = [:]
    /// 状态变化时回调（列表刷新用）。
    public var onChange: (() -> Void)?
    /// 浏览器意外退出等后台事件的提示。
    public var onError: ((String) -> Void)?

    let paths: AppPaths
    let chrome: ChromeInstallation
    let log: AppLog
    /// 追加的 Chrome 参数（集成测试用无头模式等）。
    var extraArguments: [String] = []
    /// 启动时打开的网址（集成测试用）；为空时恢复上次的标签页。
    var startURLs: [String] = []
    private var bridges: [String: ProxyBridge] = [:]
    private var injectors: [String: FingerprintInjector] = [:]
    /// 是否经调试管道注入指纹（集成测试可关闭以对照）。
    var injectsFingerprint = true
    private var launchStarted: [String: Date] = [:]
    private var pollTask: Task<Void, Never>?

    static let pollInterval: Duration = .seconds(2)
    static let launchTimeout: TimeInterval = 20
    static let stopTimeout: TimeInterval = 10

    public init(paths: AppPaths, chrome: ChromeInstallation = .resolve(), log: AppLog) {
        self.paths = paths
        self.chrome = chrome
        self.log = log
    }

    public var runningIDs: Set<String> {
        Set(states.compactMap { if case .running = $0.value { $0.key } else { nil } })
    }

    public func state(of id: String) -> BrowserRunState? { states[id] }

    // MARK: 轮询

    /// 开始定期扫描进程；应用启动时调用一次，会立即认回已经在运行的浏览器。
    public func startMonitoring() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    public func stopMonitoring() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// 扫描一次进程列表并更新状态。
    public func refresh() async {
        let profiles = paths.profilesDirectory
        let found = await Task.detached(priority: .utility) {
            ChromeProcessMatcher.mainProcesses(in: ProcessInspector.snapshot(), profilesDirectory: profiles)
        }.value
        apply(found: found)
    }

    func apply(found: [String: pid_t]) {
        var next = states
        for (id, pid) in found where next[id] != .stopping {
            next[id] = .running(pid: pid)
            launchStarted[id] = nil
        }
        for (id, state) in states where found[id] == nil {
            switch state {
            case .launching:
                // Chrome 刚启动时主进程参数可能还读不到；超时仍没有出现按失败处理
                if let started = launchStarted[id], Date().timeIntervalSince(started) > Self.launchTimeout {
                    next[id] = nil
                    launchStarted[id] = nil
                    stopBridge(id)
                    log.write(.error, "launch", "启动超时", "id=\(id)")
                    onError?("浏览器启动超时，请查看日志")
                }
            case .running, .stopping:
                next[id] = nil
                stopBridge(id)
                log.write(.info, "launch", "浏览器已退出", "id=\(id)")
            }
        }
        if next != states {
            states = next
            onChange?()
        }
    }

    // MARK: 启动

    public func launch(_ profile: BrowserProfile) async throws {
        guard chrome.isInstalled else { throw BrowserRuntimeError.chromeNotFound(chrome.executableURL.path) }
        if let state = states[profile.id], state != .stopping { throw BrowserRuntimeError.alreadyRunning }
        guard profile.fingerprint != nil else { throw BrowserRuntimeError.missingFingerprint }

        // 以进程列表为准再确认一次（可能是应用重启前留下的）
        await refresh()
        if states[profile.id] != nil { throw BrowserRuntimeError.alreadyRunning }

        states[profile.id] = .launching
        launchStarted[profile.id] = Date()
        onChange?()
        do {
            try await spawn(profile)
        } catch {
            states[profile.id] = nil
            launchStarted[profile.id] = nil
            stopBridge(profile.id)
            onChange?()
            log.write(.error, "launch", "启动失败：\(error.localizedDescription)", "id=\(profile.id)")
            throw error
        }
        // 让状态尽快从「启动中」变为「运行中」
        Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, case .launching = self.states[profile.id] else { return }
                await self.refresh()
            }
        }
    }

    private func spawn(_ profile: BrowserProfile) async throws {
        let userDataDir = paths.profilesDirectory.appendingPathComponent(profile.id, isDirectory: true)
        try FileManager.default.createDirectory(at: userDataDir, withIntermediateDirectories: true)

        var proxyServer: String?
        if let proxy = profile.proxy {
            if let direct = ChromeArguments.directProxyServer(proxy) {
                proxyServer = direct
            } else {
                let port = try await startBridge(for: profile.id, proxy: proxy)
                proxyServer = "http://127.0.0.1:\(port)"
            }
        }

        let arguments = ChromeArguments.make(
            profile: profile, userDataDirectory: userDataDir, proxyServer: proxyServer,
            remoteDebuggingPipe: injectsFingerprint, startURLs: injectsFingerprint ? [] : startURLs
        ) + extraArguments
        let logURL = paths.logsDirectory.appendingPathComponent("chrome-\(profile.id).log")
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: AppPaths.dataDirEnvironmentKey)
        environment.removeValue(forKey: ChromeInstallation.executableEnvironmentKey)

        let id = profile.id
        let started = Date()

        // 指纹注入：调试管道 fd 3 / 4。命令在 Chrome 启动前写入管道，首个窗口打开前已经生效
        var descriptors: [(child: Int32, parent: Int32)] = []
        var childEnds: [Int32] = []
        if injectsFingerprint, let fingerprint = profile.fingerprint {
            let fds = try CDPPipe.makePipes()
            let pipe = CDPPipe(readFD: fds.parentRead, writeFD: fds.parentWrite)
            let injector = FingerprintInjector(
                pipe: pipe, profile: profile, fingerprint: fingerprint,
                sessionFile: userDataDir.appendingPathComponent("bw-use-tabs.json"), log: log
            )
            injector.start(urls: startURLs)
            injectors[id] = injector
            descriptors = [(3, fds.childRead), (4, fds.childWrite)]
            childEnds = [fds.childRead, fds.childWrite]
        }
        defer { childEnds.forEach { close($0) } }

        let spawned: ChildProcess.Spawned
        do {
            spawned = try ChildProcess.spawn(
                executable: chrome.executableURL, arguments: arguments, environment: environment, logURL: logURL,
                extraDescriptors: descriptors
            ) { code in
                Task { @MainActor [weak self] in self?.childExited(id: id, code: code, after: Date().timeIntervalSince(started), logURL: logURL) }
            }
        } catch {
            injectors.removeValue(forKey: id)?.pipe.close()
            throw error
        }
        log.write(.info, "launch", "已启动「\(profile.name)」", "id=\(id) pid=\(spawned.pid) proxy=\(profile.proxy.map { "\($0.scheme.rawValue)://\($0.endpoint)" } ?? "直连")")
    }

    /// 启动的进程退出：Chrome 发现同目录已有实例时会把请求交给它后立即退出（正常）；其余情况由轮询认定状态。
    private func childExited(id: String, code: Int32, after seconds: TimeInterval, logURL: URL) {
        guard case .launching = states[id], code != 0, seconds < 5 else { return }
        states[id] = nil
        launchStarted[id] = nil
        stopBridge(id)
        onChange?()
        let message = BrowserRuntimeError.exitedEarly(code: code, logPath: logURL.path).localizedDescription
        log.write(.error, "launch", message, "id=\(id)")
        onError?(message)
    }

    // MARK: 停止

    /// 先请求正常退出（SIGTERM，Chrome 会保存会话），超时后强制结束该浏览器的全部进程。
    public func stop(_ ids: Set<String>) async {
        let targets = ids.filter { states[$0] != nil }
        guard !targets.isEmpty else { return }
        await refresh()
        var pids: [String: pid_t] = [:]
        for id in targets {
            if case .running(let pid) = states[id] { pids[id] = pid }
            states[id] = .stopping
        }
        onChange?()
        for (id, pid) in pids {
            kill(pid, SIGTERM)
            log.write(.info, "stop", "请求退出", "id=\(id) pid=\(pid)")
        }
        let profiles = paths.profilesDirectory
        let deadline = Date().addingTimeInterval(Self.stopTimeout)
        var remaining = Set(targets)
        while !remaining.isEmpty, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(300))
            let snapshot = await Task.detached { ProcessInspector.snapshot() }.value
            remaining = remaining.filter { !ChromeProcessMatcher.allProcesses(of: $0, in: snapshot, profilesDirectory: profiles).isEmpty }
        }
        if !remaining.isEmpty {
            let snapshot = await Task.detached { ProcessInspector.snapshot() }.value
            for id in remaining {
                for pid in ChromeProcessMatcher.allProcesses(of: id, in: snapshot, profilesDirectory: profiles) {
                    kill(pid, SIGKILL)
                }
                log.write(.warn, "stop", "超时未退出，已强制结束", "id=\(id)")
            }
        }
        for id in targets {
            states[id] = nil
            stopBridge(id)
        }
        onChange?()
    }

    public func stopAll() async {
        await stop(Set(states.keys))
    }

    // MARK: 代理转发

    private func startBridge(for id: String, proxy: ProxyConfig) async throws -> UInt16 {
        stopBridge(id)
        do {
            let bridge = try ProxyBridge(upstream: proxy)
            let port = try await bridge.start()
            bridges[id] = bridge
            return port
        } catch {
            throw BrowserRuntimeError.proxyBridgeFailed(error.localizedDescription)
        }
    }

    private func stopBridge(_ id: String) {
        bridges.removeValue(forKey: id)?.stop()
        injectors.removeValue(forKey: id)?.pipe.close()
    }
}

// MARK: - 日志

/// 简单的文件日志：`<日志目录>/bw-use.log`，单文件超过 5 MB 时轮转一份。
public final class AppLog: @unchecked Sendable {
    public enum Level: String, Sendable { case info = "INFO", warn = "WARN", error = "ERROR" }

    public let url: URL
    private let queue = DispatchQueue(label: "org.nsngc.bw-use.log")
    private static let maxBytes = 5 * 1024 * 1024

    public init(directory: URL) {
        url = directory.appendingPathComponent("bw-use.log")
    }

    public func write(_ level: Level, _ source: String, _ message: String, _ detail: String = "") {
        let line = "\(ISO8601DateFormatter().string(from: Date())) [\(level.rawValue)] [\(source)] \(message)\(detail.isEmpty ? "" : " | \(detail)")\n"
        let url = url
        queue.async {
            let fm = FileManager.default
            if let size = try? fm.attributesOfItem(atPath: url.path)[.size] as? Int, size > Self.maxBytes {
                let old = url.appendingPathExtension("1")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: url, to: old)
            }
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}
