import Darwin
import Foundation

/// A process as the kernel describes it.
public struct RunningProcess: Equatable, Sendable {
    public var pid: Int32
    public var parent: Int32
    /// In microseconds since 1970. With the PID it names one process for good. It is by the
    /// clock of that moment, and stays when the clock is set, so it does not tell the order.
    public var start: Int64
    public var path: String?
    /// The account that it runs as, if known.
    public var user: uid_t?
    /// The number that the kernel gave it. A later process has a higher one, and none has it again.
    public var serial: UInt64?
    /// The number of the process that started it.
    public var parentSerial: UInt64?
    /// When it was started, by the clock that nobody can set. macOS tells it only of the
    /// user's own processes, and leaves out the time asleep, so it is a range.
    public var startUptime: ClosedRange<TimeInterval>?

    public init(pid: Int32, parent: Int32, start: Int64, path: String?, user: uid_t? = nil,
                serial: UInt64? = nil, parentSerial: UInt64? = nil, startUptime: ClosedRange<TimeInterval>? = nil) {
        self.pid = pid
        self.parent = parent
        self.start = start
        self.path = path
        self.user = user
        self.serial = serial
        self.parentSerial = parentSerial
        self.startUptime = startUptime
    }
}

/// Where processes are looked up. Tests use a table of their own.
public protocol ProcessSource: Sendable {
    func process(_ pid: Int32) -> RunningProcess?
    /// The PIDs of all processes.
    var pids: [Int32] { get }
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
        let serials = Self.serials(of: pid)
        let length = proc_pidpath(pid, &path, UInt32(path.count))
        return RunningProcess(
            pid: pid, parent: info.kp_eproc.e_ppid,
            start: Int64(start.tv_sec) * 1_000_000 + Int64(start.tv_usec),
            path: length > 0 ? String(decoding: path.prefix(Int(length)).map(UInt8.init(bitPattern:)), as: UTF8.self) : nil,
            user: info.kp_eproc.e_ucred.cr_uid, serial: serials?.own, parentSerial: serials?.parent,
            startUptime: Self.startUptime(of: pid))
    }

    public var pids: [Int32] {
        var pids = [Int32](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.stride))
        return pids.prefix(Int(max(0, count))).filter { $0 > 0 }
    }

    /// PROC_PIDUNIQIDENTIFIERINFO, which is not in the public headers. The kernel answers it
    /// for processes of every user. Nil if it ever has another form.
    private static func serials(of pid: Int32) -> (own: UInt64, parent: UInt64)? {
        // The UUID of the file, both numbers, two versions of the PID, and room for more.
        var info = [UInt64](repeating: 0, count: 7)
        let size = Int32(info.count * MemoryLayout<UInt64>.stride)
        guard proc_pidinfo(pid, 17, 0, &info, size) == size, info[2] > 0 else { return nil }
        return (info[2], info[3])
    }

    private static func startUptime(of pid: Int32) -> ClosedRange<TimeInterval>? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0, usage.ri_proc_start_abstime > 0 else { return nil }
        // The log and PromptDetector count the time asleep. How much of it was before the start is unknown.
        let now = mach_absolute_time(), asleep = max(now, mach_continuous_time()) - now
        return seconds(usage.ri_proc_start_abstime)...seconds(usage.ri_proc_start_abstime + asleep)
    }

    private static func seconds(_ ticks: UInt64) -> TimeInterval {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(ticks) * Double(base.numer) / Double(base.denom) / 1e9
    }
}

/// When a log line was written.
struct LoggedTime {
    var date: Date
    /// By the clock that nobody can set, if known.
    var uptime: TimeInterval?
    /// Whether the time of day was set after that.
    var clockWasSet = false
}

/// A process as a log line names it.
struct LoggedProcess: Equatable, Sendable {
    var pid: Int32?
    var name: String?
    var identifier: String?
    var path: String?

    /// Adds what the running process tells, if it is still the same one.
    func resolved(at time: LoggedTime, in processes: some ProcessSource, withParents: Bool) -> PromptProcess {
        var result = PromptProcess(pid: pid, name: name ?? path.flatMap(programName), identifier: identifier, path: path)
        guard let running = running(at: time, in: processes) else { return result }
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

    /// The process with this PID, unless it is another one than at `time`.
    func running(at time: LoggedTime, in processes: some ProcessSource) -> RunningProcess? {
        guard let pid, let running = processes.process(pid) else { return nil }
        // One that started later took the PID over.
        guard Self.didStart(running, before: time, in: processes) else { return nil }
        if let logged = path, let path = running.path, !Self.isSame(logged: logged, running: path) { return nil }
        return running
    }

    /// Whether the process is known to have started before that. The time of day can be set in
    /// between, and does so mostly just after a Mac has started.
    private static func didStart(_ process: RunningProcess, before time: LoggedTime, in processes: some ProcessSource) -> Bool {
        if let uptime = time.uptime, let start = process.startUptime {
            if start.upperBound <= uptime { return true }
            if start.lowerBound > uptime { return false }
        }
        // The log's times are cut to milliseconds.
        if !time.clockWasSet, process.start <= Int64((time.date.timeIntervalSince1970 + 0.01) * 1_000_000) { return true }
        // Processes are numbered in the order of their start. So it started before that if
        // one with a higher number did.
        guard let uptime = time.uptime, let serial = process.serial else { return false }
        return processes.pids.contains { pid in
            guard let other = processes.process(pid), let otherSerial = other.serial, let start = other.startUptime else { return false }
            return otherSerial > serial && start.upperBound <= uptime
        }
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
            guard parents.count < mostParents, let parent = processes.process(child.parent),
                  isParent(parent, of: child) else { return (parents, false) }
            parents.append(.init(pid: parent.pid, start: parent.start))
            child = parent
        }
        return (parents, true)
    }

    /// Whether it is the process that started the other one, and has not just taken over its PID.
    private static func isParent(_ parent: RunningProcess, of child: RunningProcess) -> Bool {
        if let serial = parent.serial, let parentSerial = child.parentSerial { return serial == parentSerial }
        // A parent is never younger than its child.
        return parent.start <= child.start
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
