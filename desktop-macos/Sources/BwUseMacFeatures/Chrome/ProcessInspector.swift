import Darwin
import Foundation

/// 一个进程的 pid 与启动参数。
public struct ProcessSnapshot: Hashable, Sendable {
    public let pid: pid_t
    public let arguments: [String]

    public init(pid: pid_t, arguments: [String]) {
        self.pid = pid
        self.arguments = arguments
    }
}

/// 读取本机进程列表与启动参数（libproc + sysctl KERN_PROCARGS2），不调用 ps / pgrep。
public enum ProcessInspector {
    /// 当前用户能看到的全部进程（读不到参数的进程跳过，例如其他用户的进程、僵尸进程）。
    public static func snapshot() -> [ProcessSnapshot] {
        allPIDs().compactMap { pid in arguments(of: pid).map { ProcessSnapshot(pid: pid, arguments: $0) } }
    }

    static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled)).filter { $0 > 0 }
    }

    /// 进程的 argv（含 argv[0]）。
    public static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs(Array(buffer.prefix(size)))
    }

    /// KERN_PROCARGS2 的格式：argc（Int32）→ 可执行文件路径 → 若干 \0 → argc 个以 \0 结尾的参数 → 环境变量。
    static func parseProcArgs(_ bytes: [UInt8]) -> [String]? {
        guard bytes.count > 4 else { return nil }
        let argc = bytes.prefix(4).withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard argc > 0 else { return nil }
        var index = 4
        while index < bytes.count, bytes[index] != 0 { index += 1 } // 可执行文件路径
        while index < bytes.count, bytes[index] == 0 { index += 1 } // 对齐用的 \0
        var args: [String] = []
        while args.count < argc, index < bytes.count {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            args.append(String(decoding: bytes[start..<index], as: UTF8.self))
            index += 1
        }
        return args.count == argc ? args : nil
    }

    /// 某个进程是否还活着（含僵尸进程以外的所有状态）。
    public static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}

/// 从进程列表里认出本应用启动的 Chrome：主进程带 `--user-data-dir=<profiles>/<id>`，子进程（渲染、GPU 等）带 `--type=`。
public enum ChromeProcessMatcher {
    public static let userDataDirFlag = "--user-data-dir="

    /// 浏览器 id → 主进程 pid。只认 `profilesDirectory` 下一层的目录，别的 Chrome（用户自己的、其他版本的 bw-use）不管。
    public static func mainProcesses(in processes: [ProcessSnapshot], profilesDirectory: URL) -> [String: pid_t] {
        let root = profilesDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        var result: [String: pid_t] = [:]
        for process in processes {
            guard !process.arguments.contains(where: { $0.hasPrefix("--type=") }),
                  let id = browserID(in: process.arguments, profilesRoot: root) else { continue }
            // 同一个数据目录理论上只有一个主进程；万一有多个，取 pid 最小（最早启动）的
            if let existing = result[id], existing < process.pid { continue }
            result[id] = process.pid
        }
        return result
    }

    /// 某个浏览器相关的全部进程（主进程 + 子进程），用于强制结束。
    public static func allProcesses(of browserID: String, in processes: [ProcessSnapshot], profilesDirectory: URL) -> [pid_t] {
        let root = profilesDirectory.standardizedFileURL.resolvingSymlinksInPath().path
        return processes.filter { self.browserID(in: $0.arguments, profilesRoot: root) == browserID }.map(\.pid)
    }

    static func browserID(in arguments: [String], profilesRoot: String) -> String? {
        guard let flag = arguments.first(where: { $0.hasPrefix(userDataDirFlag) }) else { return nil }
        let raw = URL(fileURLWithPath: String(flag.dropFirst(userDataDirFlag.count))).standardizedFileURL
        // 比较父目录的真实路径（解析符号链接），目录本身可能尚未创建
        let parent = raw.deletingLastPathComponent()
        guard parent.path == profilesRoot || parent.resolvingSymlinksInPath().path == profilesRoot else { return nil }
        let id = raw.lastPathComponent
        return id.isEmpty || id.hasPrefix(".") ? nil : id
    }
}
