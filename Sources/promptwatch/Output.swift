import Darwin
import Foundation
import PromptKit

/// The lines on stdout. Each is written at once and whole.
enum Output {
    static let lock = NSLock()

    @discardableResult
    static func write(_ event: PromptEvent) -> Data {
        guard let line = try? event.line() else {
            note("an event could not be written as JSON")
            return Data()
        }
        lock.lock()
        defer { lock.unlock() }
        var rest = line[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { Darwin.write(STDOUT_FILENO, $0.baseAddress, $0.count) }
            if count >= 0 {
                rest = rest.dropFirst(count)
            } else if errno == EAGAIN {
                // The caller's pipe does not block, and is full.
                var waiting = pollfd(fd: STDOUT_FILENO, events: Int16(POLLOUT), revents: 0)
                poll(&waiting, 1, 1000)
            } else if errno == EPIPE {
                Children.endAll(andExit: 0)
            } else if errno != EINTR {
                note("cannot write: \(String(cString: strerror(errno)))")
                Children.endAll(andExit: 74)
            }
        }
        return line
    }
}

/// Ends this process on a signal, or when nobody reads its output any more, also while
/// the rest of it is busy or waits.
enum Ending {
    nonisolated(unsafe) private static var signals: [any DispatchSourceSignal] = []

    static func watch() {
        // A program that is started with a closed stdout has nobody to tell.
        guard fcntl(STDOUT_FILENO, F_GETFD) != -1 else { exit(0) }
        signal(SIGPIPE, SIG_IGN)
        let queue = DispatchQueue(label: "ending", qos: .userInitiated)
        var wanted = sigset_t()
        sigemptyset(&wanted)
        for number in [SIGTERM, SIGINT, SIGHUP] {
            sigaddset(&wanted, number)
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler {
                // Lets a line that is being written end, unless the reader is stuck.
                _ = Output.lock.lock(before: Date() + 0.5)
                Children.endAll(andExit: 128 + number)
            }
            source.activate()
            signals.append(source)
        }
        // Whoever started this may have blocked them.
        pthread_sigmask(SIG_UNBLOCK, &wanted, nil)
        Thread.detachNewThread { waitUntilNobodyReads() }
    }

    private static func waitUntilNobodyReads() {
        let queue = kqueue()
        var change = kevent(ident: UInt(STDOUT_FILENO), filter: Int16(EVFILT_WRITE),
                            flags: UInt16(EV_ADD | EV_CLEAR), fflags: 0, data: 0, udata: nil)
        // A file has no reader, and this fails or never tells of an end.
        guard queue != -1, kevent(queue, &change, 1, nil, 0, nil) == 0 else { return }
        while true {
            var event = kevent()
            let count = kevent(queue, nil, 0, &event, 1, nil)
            if count == 1 && event.flags & UInt16(EV_EOF) != 0 { Children.endAll(andExit: 0) }
            if count == -1 && errno != EINTR { return }
        }
    }
}
