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
/// child must stay in this process's group: who ends the group must end it too.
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

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The caller's other files stay closed, and its signal settings do not count.
        var signals = sigset_t()
        sigfillset(&signals)
        posix_spawnattr_setsigdefault(&attributes, &signals)
        sigemptyset(&signals)
        posix_spawnattr_setsigmask(&attributes, &signals)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let argv = strings([path] + arguments)
        let environment = strings(["PATH=/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL=C"])
        defer { (argv + environment).forEach { free($0) } }
        var pid: pid_t = 0
        let started = posix_spawn(&pid, path, &actions, &attributes, argv, environment)
        close(ends[1])
        guard started == 0 else { throw .notStarted(started) }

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
        var status: Int32 = 0
        var ended = waitpid(pid, &status, WNOHANG)
        while ended == 0 && failure == nil {
            if ContinuousClock.now >= deadline { failure = .timedOut; break }
            usleep(2000)
            ended = waitpid(pid, &status, WNOHANG)
        }
        if ended == 0 {
            kill(pid, SIGKILL)
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        }
        if let failure { throw failure }
        // The low seven bits are the signal, and the next byte is the exit code.
        let code = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + status & 0x7f
        guard code == 0 else { throw .failed(code) }
        return output
    }

    /// Copies, with the nil at the end that C wants.
    private static func strings(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
        strings.map { string in strdup(string) } + [nil]
    }
}
