import Darwin
import Foundation

/// Chrome `--remote-debugging-pipe` 的通信：fd 3 由 Chrome 读、fd 4 由 Chrome 写，消息是以 `\0` 结尾的 JSON。
/// 不开调试端口，本机其他进程无法连上。
final class CDPPipe: @unchecked Sendable {
    typealias Message = [String: Any]
    /// JSON 字典在线程间传递用的包装（内容只读）。
    struct Box: @unchecked Sendable { let value: Message }

    private let readFD: Int32
    private let writeFD: Int32
    private let lock = NSLock()
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<Box, Error>] = [:]
    private var closed = false
    private let writeQueue = DispatchQueue(label: "org.nsngc.bw-use.cdp-write")
    /// 写端是否已关闭；只在 writeQueue 上读写。fd 只能关一次：重复关闭可能关掉已被系统复用的 fd（EXC_GUARD 崩溃）。
    private var writeClosed = false
    /// 事件回调：(method, params, sessionId)。在读线程调用。
    var onEvent: ((String, Message, String?) -> Void)?
    var onClose: (() -> Void)?

    struct ProtocolError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    init(readFD: Int32, writeFD: Int32) {
        self.readFD = readFD
        self.writeFD = writeFD
    }

    func start() {
        let thread = Thread { [weak self] in self?.readLoop() }
        thread.name = "bw-use.cdp-read"
        thread.start()
    }

    /// 发送命令并等待结果；出错（含连接断开）抛错。
    @discardableResult
    func send(_ method: String, _ params: Message = [:], session: String? = nil) async throws -> Message {
        let box = Box(value: params)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Box, Error>) in
            lock.lock()
            guard !closed else {
                lock.unlock()
                continuation.resume(throwing: ProtocolError(message: "调试管道已关闭"))
                return
            }
            let id = nextID
            nextID += 1
            pending[id] = continuation
            lock.unlock()
            write(id: id, method: method, params: box.value, session: session)
        }.value
    }

    /// 发送命令，不等待结果（Chrome 启动前先写进管道缓冲区用）。
    func post(_ method: String, _ params: Message = [:], session: String? = nil) {
        lock.lock()
        let id = nextID
        nextID += 1
        lock.unlock()
        write(id: id, method: method, params: params, session: session)
    }

    private func write(id: Int, method: String, params: Message, session: String?) {
        var message: Message = ["id": id, "method": method, "params": params]
        if let session { message["sessionId"] = session }
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(0)
        let fd = writeFD
        writeQueue.async { [self] in
            guard !writeClosed else { return }
            data.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let written = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                    if written <= 0 { if errno == EINTR { continue }; return }
                    offset += written
                }
            }
        }
    }

    private func readLoop() {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(readFD, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            if count <= 0 { break }
            buffer.append(contentsOf: chunk[0..<count])
            while let end = buffer.firstIndex(of: 0) {
                let slice = buffer[buffer.startIndex..<end]
                buffer.removeSubrange(buffer.startIndex...end)
                if let object = try? JSONSerialization.jsonObject(with: slice) as? Message { dispatch(object) }
            }
        }
        shutdown()
    }

    private func dispatch(_ message: Message) {
        if let id = message["id"] as? Int {
            lock.lock()
            let continuation = pending.removeValue(forKey: id)
            lock.unlock()
            if let error = message["error"] as? Message {
                continuation?.resume(throwing: ProtocolError(message: error["message"] as? String ?? "CDP 错误"))
            } else {
                continuation?.resume(returning: Box(value: message["result"] as? Message ?? [:]))
            }
        } else if let method = message["method"] as? String {
            onEvent?(method, message["params"] as? Message ?? [:], message["sessionId"] as? String)
        }
    }

    private func shutdown() {
        lock.lock()
        closed = true
        let waiting = pending
        pending.removeAll()
        lock.unlock()
        waiting.values.forEach { $0.resume(throwing: ProtocolError(message: "调试管道已关闭")) }
        Darwin.close(readFD)
        close()
        onClose?()
    }

    /// 关闭写端：Chrome 读到 EOF 后会退出。
    func close() {
        writeQueue.async { [self] in
            guard !writeClosed else { return }
            writeClosed = true
            Darwin.close(writeFD)
        }
    }

    /// 建立一对管道：返回（父进程读、父进程写、子进程 fd3 读端、子进程 fd4 写端）。
    static func makePipes() throws -> (parentRead: Int32, parentWrite: Int32, childRead: Int32, childWrite: Int32) {
        var toChrome: [Int32] = [0, 0]
        var fromChrome: [Int32] = [0, 0]
        guard pipe(&toChrome) == 0 else { throw ChildProcess.posixError(errno, "无法创建调试管道") }
        guard pipe(&fromChrome) == 0 else {
            Darwin.close(toChrome[0]); Darwin.close(toChrome[1])
            throw ChildProcess.posixError(errno, "无法创建调试管道")
        }
        for fd in [toChrome[1], fromChrome[0]] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        return (fromChrome[0], toChrome[1], toChrome[0], fromChrome[1])
    }
}

/// 经调试管道给每个页面、iframe、Worker 应用指纹：自动附加到所有目标（新目标先暂停），
/// 设置 UA 与 Client Hints、语言、时区、CPU 核心，注入指纹脚本，然后放行。
final class FingerprintInjector: @unchecked Sendable {
    let pipe: CDPPipe
    let profile: BrowserProfile
    let fingerprint: Fingerprint
    private let script: String
    private let userAgentOverride: [String: Any]
    private let log: AppLog?
    let session: TabSession
    /// 由我们打开、等注入完成后再跳转的网址（先以 about:blank 创建标签页）。
    private let navigationLock = NSLock()
    private var pendingNavigations: [String] = []

    init(pipe: CDPPipe, profile: BrowserProfile, fingerprint: Fingerprint, sessionFile: URL, log: AppLog?) {
        self.pipe = pipe
        self.profile = profile
        self.fingerprint = fingerprint
        self.log = log
        session = TabSession(file: sessionFile)
        script = FingerprintScript.make(fingerprint)
        userAgentOverride = Self.userAgentOverride(fingerprint: fingerprint, language: profile.language)
    }

    /// 在 Chrome 启动前调用：先让自动附加生效（新目标一律暂停，等注入完成再放行），
    /// 确认后才打开窗口与标签页，保证任何页面加载前指纹都已就位。
    /// - Parameter urls: 要打开的网址；为空时恢复上次的标签页，没有记录则打开新标签页。
    func start(urls: [String]) {
        pipe.onEvent = { [weak self] method, params, sessionID in
            guard let self else { return }
            let box = CDPPipe.Box(value: params)
            switch method {
            case "Target.attachedToTarget":
                Task { await self.configure(box.value, parentSession: sessionID) }
            case "Target.targetCreated", "Target.targetInfoChanged":
                if let info = box.value["targetInfo"] as? CDPPipe.Message { self.session.update(info) }
            case "Target.targetDestroyed":
                if let id = box.value["targetId"] as? String { self.session.remove(id) }
            default: break
            }
        }
        pipe.onClose = { [session] in session.browserClosed() }
        pipe.start()
        let open = urls.isEmpty ? session.restorableURLs() : urls
        Task {
            do {
                try await pipe.send("Target.setAutoAttach", ["autoAttach": true, "waitForDebuggerOnStart": true, "flatten": true])
                try await pipe.send("Target.setDiscoverTargets", ["discover": true])
                let targets = open.isEmpty ? ["chrome://newtab/"] : open
                for (index, url) in targets.enumerated() {
                    // 网页先以 about:blank 打开，注入完成后再跳转：直接带网址创建时跨进程导航会先于注入执行
                    let isWeb = url.hasPrefix("http://") || url.hasPrefix("https://")
                    if isWeb { navigationLock.withLock { pendingNavigations.append(url) } }
                    try await pipe.send("Target.createTarget", ["url": isWeb ? "about:blank" : url, "newWindow": index == 0])
                }
            } catch {
                log?.write(.error, "fingerprint", "打开窗口失败：\(error.localizedDescription)", "id=\(profile.id)")
            }
        }
    }

    private func configure(_ params: CDPPipe.Message, parentSession: String?) async {
        guard let session = params["sessionId"] as? String,
              let info = params["targetInfo"] as? CDPPipe.Message,
              let type = info["type"] as? String else { return }
        let waiting = params["waitingForDebugger"] as? Bool ?? false
        let url = info["url"] as? String ?? ""

        // 各命令失败（某些目标不支持某个域）不影响其他命令，最后一定放行
        func call(_ method: String, _ args: CDPPipe.Message = [:]) async {
            do { try await pipe.send(method, args, session: session) } catch {
                log?.write(.warn, "fingerprint", "\(method) 失败（\(type)）：\(error.localizedDescription)")
            }
        }
        switch type {
        case "page", "iframe":
            // 注入脚本只在 Page 域启用后才会在新文档里执行
            await call("Page.enable")
            await call("Page.addScriptToEvaluateOnNewDocument", ["source": script, "runImmediately": true])
            await call("Emulation.setUserAgentOverride", userAgentOverride)
            await call("Emulation.setTimezoneOverride", ["timezoneId": fingerprint.timezone])
            await call("Emulation.setLocaleOverride", ["locale": profile.language])
            await call("Emulation.setHardwareConcurrencyOverride", ["hardwareConcurrency": fingerprint.hardwareConcurrency])
            await call("Target.setAutoAttach", ["autoAttach": true, "waitForDebuggerOnStart": true, "flatten": true])
            if waiting { await call("Runtime.runIfWaitingForDebugger") }
            if type == "page", url == "about:blank",
               let next = navigationLock.withLock({ pendingNavigations.isEmpty ? nil : pendingNavigations.removeFirst() }) {
                await call("Page.navigate", ["url": next])
            }
        case "worker", "shared_worker", "service_worker":
            await call("Network.setUserAgentOverride", userAgentOverride)
            await call("Emulation.setTimezoneOverride", ["timezoneId": fingerprint.timezone])
            await call("Runtime.evaluate", ["expression": script, "silent": true])
            await call("Target.setAutoAttach", ["autoAttach": true, "waitForDebuggerOnStart": true, "flatten": true])
            if waiting { await call("Runtime.runIfWaitingForDebugger") }
        default:
            // tab 等容器目标：继续向下附加
            await call("Target.setAutoAttach", ["autoAttach": true, "waitForDebuggerOnStart": true, "flatten": true])
            if waiting { await call("Runtime.runIfWaitingForDebugger") }
        }
    }

    // MARK: UA 与 Client Hints

    static func userAgentOverride(fingerprint: Fingerprint, language: String) -> [String: Any] {
        let os = BrowserOS(platform: fingerprint.platform)
        let full = chromeVersion(in: fingerprint.userAgent) ?? FingerprintGenerator.fallbackChromeVersion
        let major = full.split(separator: ".").first.map(String.init) ?? "120"
        let brands: [[String: String]] = [
            ["brand": "Chromium", "version": major],
            ["brand": "Google Chrome", "version": major],
            ["brand": "Not_A Brand", "version": "99"],
        ]
        let fullList: [[String: String]] = [
            ["brand": "Chromium", "version": full],
            ["brand": "Google Chrome", "version": full],
            ["brand": "Not_A Brand", "version": "99.0.0.0"],
        ]
        let (platform, platformVersion, architecture): (String, String, String) = switch os {
        case .macOS: ("macOS", "15.5.0", "arm")
        case .windows: ("Windows", "15.0.0", "x86")
        case .linux: ("Linux", "6.8.0", "x86")
        }
        return [
            "userAgent": fingerprint.userAgent,
            "acceptLanguage": ChromeArguments.acceptLanguage(language),
            "platform": fingerprint.platform,
            "userAgentMetadata": [
                "brands": brands,
                "fullVersionList": fullList,
                "fullVersion": full,
                "platform": platform,
                "platformVersion": platformVersion,
                "architecture": architecture,
                "model": "",
                "mobile": false,
                "bitness": "64",
                "wow64": false,
            ] as [String: Any],
        ]
    }

    static func chromeVersion(in userAgent: String) -> String? {
        guard let range = userAgent.range(of: #"Chrome/(\d+\.\d+\.\d+\.\d+)"#, options: .regularExpression) else { return nil }
        return String(userAgent[range].dropFirst("Chrome/".count))
    }
}

/// 记录浏览器打开的网页标签，下次启动时重新打开（替代 Chrome 自带的恢复标签页，后者会在指纹注入就位前加载页面）。
/// 存在浏览器自己的数据目录里：`<profiles>/<id>/bw-use-tabs.json`。
final class TabSession: @unchecked Sendable {
    private let file: URL
    private let lock = NSLock()
    private var tabs: [String: String] = [:]   // targetId → url
    private var order: [String] = []
    private var closing = false
    private var pendingRemoval: [String] = []

    init(file: URL) {
        self.file = file
    }

    /// 上次保存的网址（只要 http / https）。
    func restorableURLs() -> [String] {
        guard let data = try? Data(contentsOf: file), let urls = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return urls.filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }.prefix(30).map { $0 }
    }

    func update(_ info: [String: Any]) {
        guard info["type"] as? String == "page", let id = info["targetId"] as? String, let url = info["url"] as? String else { return }
        lock.withLock {
            if tabs[id] == nil { order.append(id) }
            tabs[id] = url
        }
        save()
    }

    /// 标签关闭：退出浏览器时所有标签会接连关闭，所以延迟一会儿再删，期间浏览器退出则保留。
    func remove(_ id: String) {
        lock.withLock { pendingRemoval.append(id) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            let commit = self.lock.withLock { () -> Bool in
                guard !self.closing, let index = self.pendingRemoval.firstIndex(of: id) else { return false }
                self.pendingRemoval.remove(at: index)
                self.tabs[id] = nil
                self.order.removeAll { $0 == id }
                return true
            }
            if commit { self.save() }
        }
    }

    func browserClosed() {
        lock.withLock { closing = true }
    }

    private func save() {
        let urls = lock.withLock { () -> [String] in
            guard !closing else { return [] }
            return order.compactMap { tabs[$0] }.filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
        }
        let closingNow = lock.withLock { closing }
        guard !closingNow, let data = try? JSONEncoder().encode(urls) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
