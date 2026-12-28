import Foundation
import Synchronization

public struct CaptureFailure: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public enum WindowCapture {
    public static let screencapture = URL(fileURLWithPath: "/usr/sbin/screencapture")

    /// Seconds a capture may take. The `shot` client waits 15 seconds by default,
    /// so this must be shorter for the client to see the timeout error.
    public static let defaultTimeout: TimeInterval = 10

    /// Writes an image of one window to `path`. Tests pass a stand-in `tool` and
    /// short limits.
    ///
    /// Requests run one at a time, so nothing here may wait without a limit. A
    /// tool still running after `timeout` seconds is terminated, and killed if
    /// it has not exited `killDelay` seconds after that.
    public static func capture(windowID: UInt32, to path: URL, tool: URL = screencapture,
                               timeout: TimeInterval = defaultTimeout, killDelay: TimeInterval = 2) throws {
        let p = Process()
        p.executableURL = tool
        // -l <id>  that window only
        // -o       no window shadow, so the PNG is the window and nothing else
        // -x       no shutter sound
        p.arguments = ["-l", String(windowID), "-o", "-x", path.path]
        let err = Pipe()
        p.standardError = err
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        try p.run()
        let stderr = PipeDrain(err.fileHandleForReading)

        if exited.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            if exited.wait(timeout: .now() + killDelay) == .timedOut {
                kill(p.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + killDelay)
            }
            stderr.stop()
            // Whatever it wrote is not a whole image.
            try? FileManager.default.removeItem(at: path)
            throw CaptureFailure("screencapture timed out after \(String(format: "%g", timeout)) seconds")
        }
        // The pipe normally closes with the tool. A child it left behind can
        // hold the pipe open, so do not wait long for that.
        let stderrText = String(decoding: stderr.finish(within: 1), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if p.terminationStatus != 0 {
            throw CaptureFailure("screencapture exited \(p.terminationStatus): \(stderrText.isEmpty ? "no output" : stderrText)")
        }
        guard FileManager.default.fileExists(atPath: path.path) else {
            // screencapture reports success and writes nothing when the window has
            // gone away between listing and capture. Say so plainly.
            throw CaptureFailure("screencapture wrote no file; the window may have closed")
        }
    }
}

/// Collects a pipe's output as it arrives, so a full pipe never blocks the writer.
private final class PipeDrain: Sendable {
    private let handle: FileHandle
    private let collected = Mutex(Data())
    private let closed = DispatchSemaphore(value: 0)

    init(_ handle: FileHandle) {
        self.handle = handle
        // Holds self until the pipe closes or stop() is called.
        handle.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                self.closed.signal()
            } else {
                self.collected.withLock { $0.append(data) }
            }
        }
    }

    func stop() {
        handle.readabilityHandler = nil
    }

    /// Everything written, waiting at most `limit` seconds for the pipe to close.
    func finish(within limit: TimeInterval) -> Data {
        _ = closed.wait(timeout: .now() + limit)
        stop()
        return collected.withLock { $0 }
    }
}
