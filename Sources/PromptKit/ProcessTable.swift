import Darwin
import Foundation

/// A process as the kernel describes it.
public struct RunningProcess: Equatable, Sendable {
    public var pid: Int32
    public var parent: Int32
    /// In microseconds since 1970. With the PID it names one process for good.
    public var start: Int64
    public var path: String?
    /// The account that it runs as, if known.
    public var user: uid_t?

    public init(pid: Int32, parent: Int32, start: Int64, path: String?, user: uid_t? = nil) {
        self.pid = pid
        self.parent = parent
        self.start = start
        self.path = path
        self.user = user
    }
}

/// Where processes are looked up. Tests use a table of their own.
public protocol ProcessSource: Sendable {
    func process(_ pid: Int32) -> RunningProcess?
}

/// The processes of this Mac. Asks the kernel only: no file is opened, no
/// signature is checked, and no permission is needed.
public struct SystemProcesses: ProcessSource {
    public init() {}

    public func process(_ pid: Int32) -> RunningProcess? {
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        return RunningProcess(
            pid: pid, parent: info.kp_eproc.e_ppid,
            start: Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec),
            path: length > 0 ? String(decoding: path.prefix(Int(length)).map(UInt8.init(bitPattern:)), as: UTF8.self) : nil,
            user: info.kp_eproc.e_ucred.cr_uid)
    }
}

/// A process as a log line names it.
struct LoggedProcess: Equatable, Sendable {
    var pid: Int32?
    var name: String?
    var identifier: String?
    var path: String?

    /// Adds what the running process tells, if it is still the same one.
    func resolved(at date: Date, in processes: some ProcessSource, withParents: Bool) -> PromptProcess {
        var result = PromptProcess(pid: pid, name: name ?? path.flatMap(programName), identifier: identifier, path: path)
        guard let running = running(at: date, in: processes) else { return result }
        result.start = running.start
        // Gatekeeper's line has no path. An app can be a script, and then the process is
        // the shell, whose name would mislead.
        let isScript = path == nil && identifier != nil && running.path?.contains(".app/") == false
        if let path = running.path, !isScript {
            result.path = path
            result.name = name ?? programName(path)
        }
        if withParents {
            let (parents, complete) = Self.parents(of: running, in: processes)
            result.parents = parents
            result.parentsComplete = complete ? nil : false
        }
        return result
    }

    /// The process with this PID, unless it is another one than on `date`.
    func running(at date: Date, in processes: some ProcessSource) -> RunningProcess? {
        guard let pid, let running = processes.process(pid) else { return nil }
        // The log's times are cut to milliseconds. One that started later took the PID over.
        guard running.start <= Int64((date.timeIntervalSince1970 + 0.01) * 1_000_000) else { return nil }
        if let logged = path, let path = running.path, !Self.isSame(logged: logged, running: path) { return nil }
        return running
    }

    /// Whether a program of macOS that keeps a request still runs. The start time does not
    /// count here, because these start early, when the clock may not be set yet.
    func isRunning(in processes: some ProcessSource) -> Bool {
        guard let pid, let running = processes.process(pid) else { return false }
        guard let path, let runningPath = running.path else { return true }
        return Self.isSame(logged: path, running: runningPath)
    }

    /// securityd and authd log the app's folder instead of the program in it.
    private static func isSame(logged: String, running: String) -> Bool {
        func plain(_ path: String) -> Substring {
            for prefix in ["/System/Volumes/Data/", "/private/"] where path.hasPrefix(prefix) {
                return path.dropFirst(prefix.count - 1)
            }
            return path[...]
        }
        let logged = plain(logged), running = plain(running)
        return logged == running || running.hasPrefix(logged + "/")
    }

    static let mostParents = 64

    private static func parents(of process: RunningProcess,
                                in processes: some ProcessSource) -> ([PromptProcess.Parent], complete: Bool) {
        var parents: [PromptProcess.Parent] = []
        var child = process
        while child.parent > 1 {
            // A parent is never younger than its child, so such a one has a reused PID.
            guard parents.count < mostParents, let parent = processes.process(child.parent),
                  parent.start <= child.start else { return (parents, false) }
            parents.append(.init(pid: parent.pid, start: parent.start))
            child = parent
        }
        return (parents, true)
    }
}

/// `Example` for `/Applications/Example.app/Contents/MacOS/Main` as well as for
/// `/usr/bin/Example`.
func programName(_ path: String) -> String? {
    let parts = path.split(separator: "/")
    if let end = parts.lastIndex(where: { $0.hasSuffix(".app") }),
       end == parts.count - 1 || parts.count == end + 4 && parts[end + 1] == "Contents" && parts[end + 2] == "MacOS" {
        return String(parts[end].dropLast(4))
    }
    return parts.last.map(String.init)
}

/// Whether a file is in a place that only macOS itself can write to.
func isSystemPath(_ path: String) -> Bool {
    ["/System/", "/usr/libexec/", "/usr/sbin/"].contains(where: path.hasPrefix) && !path.hasPrefix("/System/Volumes/")
}
