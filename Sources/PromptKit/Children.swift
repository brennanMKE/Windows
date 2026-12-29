import Darwin
import Foundation
import Synchronization

/// The programs that this one has started and that still run, so that none is left
/// behind when it ends.
package enum Children {
    private static let running = Mutex<Set<pid_t>>([])

    /// `posix_spawn`, in this process's group: who ends the group must end the child too.
    static func start(_ path: String, _ arguments: [String], _ environment: [String],
                      _ actions: inout posix_spawn_file_actions_t?) throws(LogError) -> pid_t {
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
        let argv = strings([path] + arguments), environment = strings(environment)
        defer { (argv + environment).forEach { free($0) } }
        let result = running.withLock { running -> (pid_t, Int32) in
            var pid: pid_t = 0
            let error = posix_spawn(&pid, path, &actions, &attributes, argv, environment)
            if error == 0 { running.insert(pid) }
            return (pid, error)
        }
        guard result.1 == 0 else { throw .notStarted(result.1) }
        return result.0
    }

    /// The exit code, or 128 and the signal's number, or nil while it runs.
    static func result(of pid: pid_t) -> Int32? {
        running.withLock { running in
            var status: Int32 = 0
            let ended = waitpid(pid, &status, WNOHANG)
            if ended == 0 || ended == -1 && errno == EINTR { return nil }
            running.remove(pid)
            // The low seven bits are the signal, and the next byte is the exit code.
            return status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + status & 0x7f
        }
    }

    /// Waits until it has ended, and kills it at the deadline or if `isNeeded` is false.
    static func finish(_ pid: pid_t, by deadline: ContinuousClock.Instant, isNeeded: Bool = true) throws(LogError) -> Int32 {
        var isKilled = false
        while true {
            if let code = result(of: pid) {
                if isKilled && isNeeded { throw .timedOut }
                return code
            }
            if !isKilled && (!isNeeded || ContinuousClock.now >= deadline) {
                kill(pid, SIGKILL)
                isKilled = true
            }
            usleep(2000)
        }
    }

    /// Kills what still runs and ends this process. Nothing can be started meanwhile.
    package static func endAll(andExit code: Int32) -> Never {
        running.withLock { running in
            for pid in running { kill(pid, SIGKILL) }
            _exit(code)
        }
    }

    /// Copies, with the nil at the end that C wants.
    private static func strings(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
        strings.map { string in strdup(string) } + [nil]
    }
}

/// Runs a program and hands it something to read.
package enum CommandInput {
    /// Returns the exit code. What the program prints goes to this one's stderr. It gets no
    /// arguments, and the environment of this process.
    package static func run(_ path: String, input: Data, timeout: TimeInterval) throws(LogError) -> Int32 {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { throw .notStarted(errno) }
        defer { if ends[1] != -1 { close(ends[1]) } }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, ends[0], 0)
        posix_spawn_file_actions_adddup2(&actions, 2, 1)
        posix_spawn_file_actions_adddup2(&actions, 2, 2)

        let deadline = ContinuousClock.now + .seconds(timeout)
        let environment = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        let started = Result { () throws(LogError) in try Children.start(path, [], environment, &actions) }
        close(ends[0])
        let pid = try started.get()

        // The program may read slowly or not at all, and that must not stop this one.
        _ = fcntl(ends[1], F_SETFL, O_NONBLOCK)
        // If it closes its input, that is an error here and not the end of this process.
        _ = fcntl(ends[1], F_SETNOSIGPIPE, 1)
        var rest = input[...]
        while !rest.isEmpty, ContinuousClock.now < deadline {
            let count = rest.withUnsafeBytes { write(ends[1], $0.baseAddress, $0.count) }
            if count > 0 {
                rest = rest.dropFirst(count)
            } else if errno == EAGAIN {
                var waiting = pollfd(fd: ends[1], events: Int16(POLLOUT), revents: 0)
                poll(&waiting, 1, 100)
            } else if errno != EINTR {
                break // It has closed its input, which is its own affair.
            }
        }
        close(ends[1])
        ends[1] = -1
        return try Children.finish(pid, by: deadline)
    }
}
