import Foundation
import Testing
@testable import PromptKit

/// The runs of `--on-event`, with small scripts.
@Suite struct CommandInputTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "CommandInputTests-\(UUID().uuidString)")

    /// Runs a script, and returns its exit code and what it left in the file `out`.
    private func run(_ script: String, input: String = "", timeout: TimeInterval = 20) throws -> (Int32, String) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "script")
        try "#!/bin/sh\ncd \"$(dirname \"$0\")\" || exit 99\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        let code = try CommandInput.run(file.path, input: Data(input.utf8), timeout: timeout)
        return (code, (try? String(contentsOf: folder.appending(path: "out"), encoding: .utf8)) ?? "")
    }

    /// No shell reads the event, so nothing in it is a command.
    @Test func theProgramGetsTheLineAsItIs() throws {
        let line = #"{"name":"$(touch pwned) `touch pwned`; touch pwned '\" & | \n"}"# + "\n"
        let (code, output) = try run("cat >out; ls >>out; echo \"$#\" >>out", input: line)
        #expect(code == 0)
        #expect(output == line + "out\nscript\n0\n")
    }

    /// More than a pipe holds.
    @Test func aLongLineArrivesWhole() throws {
        let line = String(repeating: "x", count: 300_000)
        let (code, output) = try run("sleep 0.2; cat >out", input: line)
        #expect(code == 0)
        #expect(output.count == line.count)
    }

    @Test func aProgramThatDoesNotReadIsNoProblem() throws {
        #expect(try run("exit 3", input: String(repeating: "x", count: 300_000)).0 == 3)
    }

    /// Also while the input still waits to be read.
    @Test(arguments: [0, 300_000])
    func aProgramThatHangsIsEnded(_ length: Int) throws {
        let input = String(repeating: "x", count: length), start = ContinuousClock.now
        #expect(throws: LogError.timedOut) { try run("exec sleep 60", input: input, timeout: 0.5) }
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func aProgramThatIsMissingIsTold() {
        #expect(throws: LogError.notStarted(ENOENT)) {
            try CommandInput.run("/nonexistent/program", input: Data(), timeout: 1)
        }
    }

    /// Who ends the group must end the child too.
    @Test func theProgramStaysInTheGroup() throws {
        let (_, output) = try run("ps -o pgid= -p $$ >out")
        #expect(Int32(output.trimmingCharacters(in: .whitespacesAndNewlines)) == getpgrp())
    }
}
