import Foundation

public struct CaptureFailure: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public enum WindowCapture {
    public static let screencapture = URL(fileURLWithPath: "/usr/sbin/screencapture")

    /// Writes an image of one window to `path`. Tests pass a stand-in `tool`.
    public static func capture(windowID: UInt32, to path: URL,
                               tool: URL = screencapture) throws {
        let p = Process()
        p.executableURL = tool
        // -l <id>  that window only
        // -o       no window shadow, so the PNG is the window and nothing else
        // -x       no shutter sound
        p.arguments = ["-l", String(windowID), "-o", "-x", path.path]
        let err = Pipe()
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        let stderrText = String(data: err.fileHandleForReading.readDataToEndOfFile(),
                                encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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
