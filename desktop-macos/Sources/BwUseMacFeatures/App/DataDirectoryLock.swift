import Darwin
import Foundation

/// 数据目录锁：同一个数据目录同时只允许一个 bw-use 实例使用（否则两个实例会互相清理对方的导入暂存、争抢浏览器进程）。
/// 不同数据目录（例如测试用的临时目录）互不影响。锁随进程退出自动释放。
public final class DataDirectoryLock {
    private let fd: Int32
    /// 本进程已持有的锁（按路径）：重新打开窗口时复用，避免被自己的锁挡住。
    nonisolated(unsafe) private static var held: [String: DataDirectoryLock] = [:]
    private static let registry = NSLock()

    private init(fd: Int32) {
        self.fd = fd
    }

    deinit { Darwin.close(fd) }

    public struct Busy: LocalizedError {
        public let path: String
        public var errorDescription: String? { "数据目录正被另一个 bw-use 使用：\(path)。请先退出另一个 bw-use。" }
    }

    public static func acquire(_ directory: URL) throws -> DataDirectoryLock {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // 目录已存在后再解析真实路径（/tmp 与 /private/tmp 等），保证同一目录只有一个键
        let key = directory.standardizedFileURL.resolvingSymlinksInPath().path
        registry.lock()
        defer { registry.unlock() }
        if let existing = held[key] { return existing }
        let path = directory.appendingPathComponent(".bw-use.lock").path
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ChildProcess.posixError(errno, "无法创建锁文件 \(path)") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let code = errno
            Darwin.close(fd)
            if code == EWOULDBLOCK { throw Busy(path: directory.path) }
            throw ChildProcess.posixError(code, "无法锁定数据目录 \(directory.path)（该磁盘可能不支持文件锁）")
        }
        let lock = DataDirectoryLock(fd: fd)
        held[key] = lock
        return lock
    }
}
