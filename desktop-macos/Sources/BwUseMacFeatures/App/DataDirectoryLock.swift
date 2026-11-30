import Darwin
import Foundation

/// 数据目录锁：同一个数据目录同时只允许一个 bw-use 实例使用（否则两个实例会互相清理对方的导入暂存、争抢浏览器进程）。
/// 不同数据目录（例如测试用的临时目录）互不影响。锁随进程退出自动释放。
public final class DataDirectoryLock {
    private let fd: Int32

    private init(fd: Int32) {
        self.fd = fd
    }

    deinit { Darwin.close(fd) }

    public struct Busy: LocalizedError {
        public let path: String
        public var errorDescription: String? { "数据目录正被另一个 bw-use 使用：\(path)。请先退出另一个窗口。" }
    }

    public static func acquire(_ directory: URL) throws -> DataDirectoryLock {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent(".bw-use.lock").path
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ChildProcess.posixError(errno, "无法创建锁文件 \(path)") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(fd)
            throw Busy(path: directory.path)
        }
        return DataDirectoryLock(fd: fd)
    }
}
