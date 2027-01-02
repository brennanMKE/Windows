import Darwin
import Foundation

/// One entry of the system log.
public struct LogEntry: Equatable, Sendable {
    public var date: Date
    /// Seconds since the Mac started, by the clock of `PromptDetector`. Unlike the time of
    /// day, nobody can set it back. Nil if unknown.
    public var uptime: TimeInterval?
    /// The file name of the program that logged it.
    public var process: String
    public var pid: Int32
    public var thread: UInt64
    /// The program's file, if known.
    public var path: String?
    public var message: String

    public init(date: Date, uptime: TimeInterval? = nil, process: String, pid: Int32, thread: UInt64, path: String? = nil, message: String) {
        self.date = date
        self.uptime = uptime
        self.process = process
        self.pid = pid
        self.thread = thread
        self.path = path
        self.message = message
    }
}

/// Where log entries come from. Tests use recorded ones.
public protocol LogSource: Sendable {
    /// What was logged in the last seconds, oldest first. It may hold more than what
    /// matters for prompts.
    func entries(last seconds: Int) throws -> [LogEntry]
}

/// Reads a stretch of the log of this Mac with `log show`. The user must be an
/// administrator, but no permission is needed.
///
/// Each read takes about a second and a third of a second of CPU time, and more for a
/// longer stretch: docs/prompt-kinds.md has numbers. So read it only while a prompt's
/// window is up. macOS keeps some of the lines for only a few minutes.
public struct SystemLog: LogSource {
    /// Seconds that one read may take.
    public var timeout: TimeInterval

    public init(timeout: TimeInterval = 15) {
        self.timeout = timeout
    }

    public func entries(last seconds: Int) throws -> [LogEntry] {
        let output = try CommandOutput.run(
            "/usr/bin/log", Self.arguments(last: seconds), timeout: timeout, limit: 64 << 20)
        return try Self.entries(in: output)
    }

    static func arguments(last seconds: Int) -> [String] {
        // Without --info, half of the lines are missing.
        ["show", "--last", "\(max(1, seconds))s", "--info", "--style", "ndjson", "--predicate", predicate]
    }

    /// Only the lines that `PromptLog` reads. The list of processes comes first because
    /// that makes a long read a quarter cheaper.
    static let predicate = """
        (process IN {"tccd", "securityd", "authd", "nehelper", "syspolicyd", "CoreServicesUIAgent"} AND \
        ((process == "tccd" AND (eventMessage BEGINSWITH "AUTHREQ_PROMPTING" OR \
        eventMessage BEGINSWITH "AUTHREQ_ATTRIBUTION" OR eventMessage BEGINSWITH "AUTHREQ_RESULT" OR \
        (eventMessage BEGINSWITH "AUTHREQ_CTX" AND eventMessage CONTAINS "preflight=no") OR \
        eventMessage BEGINSWITH "Delaying prompt for" OR eventMessage BEGINSWITH "AttributionChain:" OR \
        eventMessage BEGINSWITH "Prompting for access to indirect object" OR \
        eventMessage CONTAINS "function=TCCAccessRequestIndirect, msgID=")) OR \
        (process == "securityd" AND (eventMessage BEGINSWITH "displaying keychain prompt for" OR \
        eventMessage BEGINSWITH "Retrieved UID " OR \
        eventMessage CONTAINS "user approved 'allow' for" OR eventMessage CONTAINS "user did not approve 'allow' for")) OR \
        (process == "authd" AND (eventMessage CONTAINS " evaluates " OR \
        eventMessage CONTAINS "running mechanism builtin:authenticate" OR eventMessage CONTAINS "(engine ")) OR \
        (process == "nehelper" AND (eventMessage BEGINSWITH "Local network preference not yet set" OR \
        eventMessage BEGINSWITH "User responded with local network")) OR \
        (process == "syspolicyd" AND (eventMessage BEGINSWITH "present prompt:" OR \
        eventMessage BEGINSWITH "Prompt shown" OR eventMessage BEGINSWITH "handle prompt response" OR \
        eventMessage BEGINSWITH "Terminating process due to Gatekeeper rejection")) OR \
        (process == "CoreServicesUIAgent" AND eventMessage BEGINSWITH "LAUNCH: Successful launched"))) OR \
        (subsystem == "com.apple.xpc" AND category == "connection" AND \
        eventMessage ENDSWITH "listener=false peer=false name=com.apple.universalaccessAuthWarn")
        """

    /// The programs of macOS whose lines count. Any program can have such a name, so
    /// its file must be one of macOS's own.
    private static let trusted: Set = [
        "tccd", "securityd", "authd", "nehelper", "syspolicyd", "CoreServicesUIAgent",
    ]

    /// Reads the output of `log show --style ndjson`.
    static func entries(in output: Data, boot: String = PromptWatch.currentBootSession()) throws(LogError) -> [LogEntry] {
        struct Line: Decodable {
            var timestamp, processImagePath, eventMessage, bootUUID: String?
            var machTimestamp: UInt64?
            var processID: Int32?
            var threadID: UInt64?
            var finished: Int?
        }
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        let decoder = JSONDecoder()
        var ticks = mach_timebase_info_data_t()
        mach_timebase_info(&ticks)
        let secondsPerTick = Double(ticks.numer) / Double(ticks.denom) / 1e9
        var entries: [LogEntry] = []
        var isWhole = false
        for text in output.split(separator: UInt8(ascii: "\n")) {
            guard let line = try? decoder.decode(Line.self, from: text) else { continue }
            if line.finished == 1 { isWhole = true }
            guard let date = line.timestamp.flatMap(dates.date), let path = line.processImagePath,
                  let message = line.eventMessage, let pid = line.processID, let thread = line.threadID else { continue }
            let process = path.split(separator: "/").last.map(String.init) ?? path
            if trusted.contains(process) && !isSystemPath(path) { continue }
            // It counts from the start of the Mac, so one from before that says nothing now.
            let uptime = line.bootUUID == boot ? line.machTimestamp.map { Double($0) * secondsPerTick } : nil
            entries.append(LogEntry(
                date: date, uptime: uptime, process: process, pid: pid, thread: thread, path: path, message: message))
        }
        // An output that was cut off can lack the line that says a prompt has ended.
        guard isWhole else { throw .incomplete }
        return entries
    }
}
