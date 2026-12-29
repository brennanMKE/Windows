import Darwin
import Foundation

public enum LogError: Error, Equatable {
    case notStarted(Int32)
    case timedOut
    /// The exit code, or 128 and the signal's number.
    case failed(Int32)
    case tooMuch
    /// The output ended before the mark that `log` puts at the end.
    case incomplete
}

/// Runs a program and returns what it prints. Not `Foundation.Process`, because the
/// child must stay in this process's group.
enum CommandOutput {
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval, limit: Int) throws(LogError) -> Data {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { throw .notStarted(errno) }
        defer { close(ends[0]) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, ends[1], 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)

        let started = Result { () throws(LogError) in
            try Children.start(path, arguments, ["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL=C"], &actions)
        }
        close(ends[1])
        let pid = try started.get()

        let deadline = ContinuousClock.now + .seconds(timeout)
        var output = Data()
        var failure: LogError?
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while failure == nil {
            let left = (deadline - ContinuousClock.now) / .milliseconds(1)
            guard left > 0 else { failure = .timedOut; break }
            var waiting = pollfd(fd: ends[0], events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, Int32(left.rounded(.up))) > 0 else { continue }
            let count = read(ends[0], &buffer, buffer.count)
            if count == 0 { break }
            if count > 0 { output.append(contentsOf: buffer[..<count]) }
            if output.count > limit { failure = .tooMuch }
        }

        // The end of the output is normally the end of the program too.
        let code = try Children.finish(pid, by: deadline, isNeeded: failure == nil)
        if let failure { throw failure }
        guard code == 0 else { throw .failed(code) }
        return output
    }
}
