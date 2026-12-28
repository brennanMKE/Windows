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
}

@Suite struct FileSweepTests {
    @Test func removesOnlyOldItems() throws {
        try withTemporaryDirectory { dir in
            let now = Date()
            for (name, age) in [("old.png", 7200.0), ("new.png", 60.0)] {
                let file = dir.appendingPathComponent(name)
                try Data().write(to: file)
                try FileManager.default.setAttributes(
                    [.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: file.path)
            }
            FileSweep.removeItems(in: dir, modifiedBefore: now.addingTimeInterval(-3600))
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["new.png"])
        }
    }
}
