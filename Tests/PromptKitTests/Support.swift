import Foundation
import PromptSamples
import WindowKit
@testable import PromptKit

/// Processes that a test makes up.
final class ProcessTable: ProcessSource, @unchecked Sendable {
    var processes: [Int32: RunningProcess] = [:]

    init(_ processes: [RunningProcess] = []) {
        for process in processes { self.processes[process.pid] = process }
    }

    func process(_ pid: Int32) -> RunningProcess? { processes[pid] }
    var pids: [Int32] { Array(processes.keys) }
}

/// A log that a test makes up. Counts the reads.
final class RecordedLog: LogSource, @unchecked Sendable {
    var recorded: [LogEntry]
    var error: LogError?
    private(set) var reads: [Int] = []

    init(_ entries: [LogEntry] = []) { recorded = entries }

    func entries(last seconds: Int) throws -> [LogEntry] {
        reads.append(seconds)
        if let error { throw error }
        return recorded
    }
}

extension PromptSample {
    /// The entries of a log file, from `log show --style compact`. An entry can go on in
    /// the lines after it.
    func entries(_ file: String, withInfo: Bool = true) throws -> [LogEntry] {
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.timeZone = .gmt
        dates.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        var entries: [LogEntry] = []
        var isLeftOut = false
        for line in try text(file).split(separator: "\n") {
            if let match = line.wholeMatch(of: /([\d-]+ [\d:.]+) +(\w+) +(\S+)\[(\d+):(\w+)\] (?:\[[^\]]*\] )?(.*)/),
               let date = dates.date(from: String(match.1)) {
                isLeftOut = !withInfo && match.2 == "I"
                if isLeftOut { continue }
                entries.append(LogEntry(
                    date: date, process: String(match.3), pid: Int32(match.4)!, thread: UInt64(match.5, radix: 16)!,
                    message: String(match.6)))
            } else if !isLeftOut {
                entries[entries.count - 1].message += "\n" + line
            }
        }
        return entries
    }

    /// Every process that the log names, as if all of them still ran.
    func processes() throws -> ProcessTable {
        let table = ProcessTable()
        for entry in try entries("raised.log") + entries("ended.log") {
            table.processes[entry.pid] = RunningProcess(pid: entry.pid, parent: 1, start: 1, path: nil)
            for match in entry.message.matches(of: /pid=(\d+)|\((?:PID )?(\d+)\)/) {
                guard let pid = Int32(match.1 ?? match.2!) else { continue }
                table.processes[pid] = RunningProcess(pid: pid, parent: 1, start: 1, path: nil)
            }
        }
        return table
    }
}

func window(id: UInt32 = 1, pid: Int32 = 100, bundleID: String = "com.apple.UserNotificationCenter",
            appName: String = "Example", layer: Int = 8) -> WindowInfo {
    WindowInfo(windowID: id, pid: pid, bundleID: bundleID, appName: appName, title: "",
               width: 4, height: 4, onScreen: true, layer: layer)
}
