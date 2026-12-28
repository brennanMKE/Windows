import Foundation
import Testing
@testable import WindowKit

/// These use harmless stand-ins and never run the real `screencapture`.
@Suite struct WindowCaptureTests {
    @Test func reportsAFailedTool() throws {
        try withTemporaryDirectory { dir in
            #expect(throws: CaptureFailure("screencapture exited 1: no output")) {
                try WindowCapture.capture(windowID: 1, to: dir.appendingPathComponent("a.png"),
                                          tool: URL(fileURLWithPath: "/usr/bin/false"))
            }
        }
    }

    @Test func reportsAMissingFile() throws {
        try withTemporaryDirectory { dir in
            #expect(throws: CaptureFailure("screencapture wrote no file; the window may have closed")) {
                try WindowCapture.capture(windowID: 1, to: dir.appendingPathComponent("a.png"),
                                          tool: URL(fileURLWithPath: "/usr/bin/true"))
            }
        }
    }

    /// Writes a shell script to stand in for `screencapture`. `$5` is the image path.
    private func standIn(_ script: String, in dir: URL) throws -> URL {
        let tool = dir.appendingPathComponent("tool-\(UUID().uuidString)")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        return tool
    }

    /// The `shot` client waits 15 seconds by default, and must outlast this limit
    /// to report the real error.
    @Test func theDefaultTimeoutIsShorterThanTheClientsWait() {
        #expect(WindowCapture.defaultTimeout == 10)
    }

    @Test func stopsAToolThatNeverExitsAndHandlesTheNext() throws {
        try withTemporaryDirectory { dir in
            let image = dir.appendingPathComponent("a.png")
            let hung = try standIn(#"echo partial > "$5"; echo $$ > "$5.pid"; exec sleep 60"#, in: dir)
            #expect(throws: CaptureFailure("screencapture timed out after 1 seconds")) {
                try WindowCapture.capture(windowID: 1, to: image, tool: hung, timeout: 1)
            }
            #expect(try !isRunning(pidFile: image.path + ".pid"))
            #expect(!FileManager.default.fileExists(atPath: image.path), "a partial image was left behind")

            try WindowCapture.capture(windowID: 1, to: image, tool: standIn(#"echo image > "$5""#, in: dir))
            #expect(FileManager.default.fileExists(atPath: image.path))
        }
    }

    @Test func killsAToolThatIgnoresTermination() throws {
        try withTemporaryDirectory { dir in
            let image = dir.appendingPathComponent("a.png")
            // An ignored signal stays ignored across exec.
            let stubborn = try standIn(#"trap '' TERM; echo $$ > "$5.pid"; exec sleep 60"#, in: dir)
            let elapsed = ContinuousClock().measure {
                #expect(throws: CaptureFailure("screencapture timed out after 1 seconds")) {
                    try WindowCapture.capture(windowID: 1, to: image, tool: stubborn,
                                              timeout: 1, killDelay: 0.5)
                }
            }
            #expect(elapsed >= .seconds(1.5), "it stopped before it was killed")
            #expect(try !isRunning(pidFile: image.path + ".pid"))
        }
    }

    /// 200 kB is more than a pipe holds, so the tool can only finish if its
    /// output is read while it runs.
    @Test func readsAllOfALongErrorMessage() throws {
        try withTemporaryDirectory { dir in
            let noisy = try standIn(#"head -c 200000 /dev/zero | tr '\0' x >&2; exit 3"#, in: dir)
            let expected = "screencapture exited 3: " + String(repeating: "x", count: 200_000)
            do {
                try WindowCapture.capture(windowID: 1, to: dir.appendingPathComponent("a.png"), tool: noisy)
                Issue.record("expected a failure")
            } catch let failure as CaptureFailure {
                #expect(failure.description == expected)
            }
        }
    }

    @Test func doesNotWaitForAChildHoldingThePipe() throws {
        try withTemporaryDirectory { dir in
            let tool = try standIn("echo broken >&2; sleep 8 & exit 1", in: dir)
            let elapsed = ContinuousClock().measure {
                #expect(throws: CaptureFailure("screencapture exited 1: broken")) {
                    try WindowCapture.capture(windowID: 1, to: dir.appendingPathComponent("a.png"), tool: tool)
                }
            }
            #expect(elapsed < .seconds(5))
        }
    }

    private func isRunning(pidFile: String) throws -> Bool {
        let text = try String(contentsOfFile: pidFile, encoding: .utf8)
        let pid = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        return kill(pid, 0) == 0
    }
}

@Suite struct FileSweepTests {
    private let now = Date()

    private func write(_ name: String, age: TimeInterval, in dir: URL) throws {
        let file = dir.appendingPathComponent(name)
        try Data().write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: file.path)
    }

    private func names(in dir: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
    }

    @Test func removesOnlyOldItems() throws {
        try withTemporaryDirectory { dir in
            try write("old.png", age: 7200, in: dir)
            try write("new.png", age: 60, in: dir)
            FileSweep.removeItems(in: dir, modifiedBefore: now.addingTimeInterval(-3600))
            #expect(try names(in: dir) == ["new.png"])
        }
    }

    @Test func removesOldLeftoversButNeverPendingRequests() throws {
        try withTemporaryDirectory { dir in
            for kind in ["json", "json.tmp", "response.json", "response.json.tmp"] {
                try write("old.\(kind)", age: 7200, in: dir)
                try write("new.\(kind)", age: 60, in: dir)
            }
            FileSweep.removeLeftovers(inRequests: dir, modifiedBefore: now.addingTimeInterval(-3600))
            #expect(try names(in: dir) == ["new.json", "new.json.tmp", "new.response.json",
                                           "new.response.json.tmp", "old.json"])
        }
    }
}
