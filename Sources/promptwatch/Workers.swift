import Foundation
import PromptKit
import Synchronization

/// Reads the log and searches it on a thread of its own, one read at a time, because that
/// takes a second and sometimes many. Looking goes on meanwhile.
final class LogReader: Sendable {
    typealias Finished = (read: PromptDetector.LogRead, result: Result<LogFindings, any Error>)

    private let queue = DispatchQueue(label: "log", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let state = Mutex<(isBusy: Bool, finished: Finished?)>((false, nil))
    private let wake: DispatchSemaphore

    /// `wake` is signaled when a read has ended.
    init(wake: DispatchSemaphore) {
        self.wake = wake
    }

    /// Until its result has been taken.
    var isBusy: Bool { state.withLock { $0.isBusy } }

    func start(_ read: PromptDetector.LogRead) {
        state.withLock { $0.isBusy = true }
        queue.async { [self] in
            let result = Result { LogFindings(try SystemLog().entries(last: read.seconds)) }
            state.withLock { $0.finished = (read, result) }
            wake.signal()
        }
    }

    func takeResult() -> Finished? {
        state.withLock { state in
            guard let finished = state.finished else { return nil }
            state = (false, nil)
            return finished
        }
    }
}

/// Runs the program of `--on-event`, one event after the other. A slow one delays only
/// later runs of itself, and one that hangs is ended.
final class Hook: Sendable {
    private static let timeout: TimeInterval = 30
    private static let mostWaiting = 100

    private let program: String
    private let queue = DispatchQueue(label: "on-event", autoreleaseFrequency: .workItem)
    private let waiting = Mutex(0)

    init(_ program: String) {
        self.program = program
    }

    func run(_ line: Data) {
        let hasRoom = waiting.withLock { waiting in
            guard waiting < Self.mostWaiting else { return false }
            waiting += 1
            return true
        }
        guard hasRoom else { return note("--on-event is too slow, so it misses an event") }
        queue.async { [self] in
            do {
                let code = try CommandInput.run(program, input: line, timeout: Self.timeout)
                if code != 0 { note("--on-event ended with \(code)") }
            } catch {
                note("--on-event: \(error)")
            }
            waiting.withLock { $0 -= 1 }
        }
    }
}
