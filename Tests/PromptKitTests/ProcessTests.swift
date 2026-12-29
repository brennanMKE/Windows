import Foundation
import Testing
@testable import PromptKit

@Suite struct ProcessTests {
    private let date = Date(timeIntervalSince1970: 1000)
    private func running(_ pid: Int32, parent: Int32 = 1, start: Int64 = 900_000_000, path: String? = "/bin/ls") -> RunningProcess {
        RunningProcess(pid: pid, parent: parent, start: start, path: path)
    }
    private func resolve(_ logged: LoggedProcess, _ table: [RunningProcess]) -> PromptProcess {
        logged.resolved(at: date, in: ProcessTable(table), withParents: true)
    }

    @Test func theRunningProcessAddsItsStartAndParents() {
        let found = resolve(LoggedProcess(pid: 9, identifier: "com.apple.ls", path: "/bin/ls"),
                            [running(9, parent: 8), running(8, parent: 7, start: 5), running(7, start: 4)])
        #expect(found == PromptProcess(
            pid: 9, start: 900_000_000, name: "ls", identifier: "com.apple.ls", path: "/bin/ls",
            parents: [.init(pid: 8, start: 5), .init(pid: 7, start: 4)]))
    }

    /// What the log says is kept, and nothing about the process that has the PID now.
    @Test(arguments: [RunningProcess(pid: 9, parent: 1, start: 1_001_000_000, path: "/bin/ls"),
                      RunningProcess(pid: 9, parent: 1, start: 900_000_000, path: "/bin/cat"),
                      RunningProcess(pid: 8, parent: 1, start: 1, path: "/bin/ls")])
    func aReusedPIDGivesNothing(_ other: RunningProcess) {
        #expect(resolve(LoggedProcess(pid: 9, path: "/bin/ls"), [other]) == PromptProcess(pid: 9, name: "ls", path: "/bin/ls"))
    }

    @Test func aBundleInTheLogIsTheProgramInIt() {
        let program = "/private/tmp/Some App.app/Contents/MacOS/Main"
        let found = resolve(LoggedProcess(pid: 9, path: "/tmp/Some App.app"), [running(9, path: program)])
        #expect(found.path == program)
        #expect(found.name == "Some App")
        #expect(found.start != nil)
    }

    /// The kernel runs the shell for it, and that is not the name of the app.
    @Test func anAppThatIsAScriptHasNoName() {
        let found = resolve(LoggedProcess(pid: 9, identifier: "com.example.app"), [running(9, path: "/bin/sh")])
        #expect(found == PromptProcess(pid: 9, start: 900_000_000, identifier: "com.example.app", parents: []))
        let app = resolve(LoggedProcess(pid: 9, identifier: "com.example.app"),
                          [running(9, path: "/Applications/Example.app/Contents/MacOS/Main")])
        #expect(app.name == "Example")
    }

    @Test func theParentsStopWhereTheyAreUnknown() {
        let missing = resolve(LoggedProcess(pid: 9), [running(9, parent: 8)])
        #expect(missing.parents == [])
        #expect(missing.parentsComplete == false)
        // Younger than its child, so another process has that PID now.
        let reused = resolve(LoggedProcess(pid: 9), [running(9, parent: 8), running(8, start: 950_000_000)])
        #expect(reused.parents == [])
        #expect(reused.parentsComplete == false)
        let long = (0..<100).map { running(200 - $0, parent: 199 - $0) }
        let cut = resolve(LoggedProcess(pid: 200), long)
        #expect(cut.parents?.count == 64)
        #expect(cut.parentsComplete == false)
    }

    @Test(arguments: [("/Applications/Example.app/Contents/MacOS/Main", "Example"), ("/bin/ls", "ls"), ("/tmp/Example.app", "Example"),
                      ("/Applications/Example.app/Contents/Helpers/tool", "tool")])
    func programsHaveTheNameThatPeopleKnow(_ path: String, _ name: String) {
        #expect(programName(path) == name)
    }

    /// The agreed event format.
    @Test func unknownFieldsAreLeftOut() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func json(_ process: PromptProcess) throws -> String { String(decoding: try encoder.encode(process), as: UTF8.self) }
        #expect(try json(PromptProcess(name: "Example", identifier: "com.example")) == #"{"identifier":"com.example","name":"Example"}"#)
        #expect(try json(PromptProcess(pid: 9, start: 5, path: "/bin/ls", parents: [.init(pid: 8, start: 4)], parentsComplete: false))
            == #"{"parents":[{"pid":8,"start":4}],"parentsComplete":false,"path":"/bin/ls","pid":9,"start":5}"#)
    }

    @Test func thisProcessIsFound() throws {
        let own = try #require(SystemProcesses().process(getpid()))
        #expect(own.parent == getppid())
        #expect(own.path?.hasPrefix("/") == true)
        let age = Date.now.timeIntervalSince1970 - Double(own.start) / 1_000_000
        #expect(age > 0 && age < 3600)
        #expect(SystemProcesses().process(1)?.start != nil)
        #expect(SystemProcesses().process(0) == nil)
        #expect(SystemProcesses().process(-5) == nil)
    }
}

@Suite struct SystemLogTests {
    private func line(_ path: String, _ message: String) -> String {
        #"{"timezoneName":"","messageType":"Default","eventType":"logEvent","subsystem":"com.apple.TCC","threadID":7410,"processImagePath":"\#(path)","timestamp":"2026-12-29 04:56:26.894123-0800","eventMessage":"\#(message)","processID":409}"#
    }
    private let end = #"{"count":1,"finished":1}"#
    private let tccd = #"\/System\/Library\/PrivateFrameworks\/TCC.framework\/Support\/tccd"#

    @Test func entriesAreRead() throws {
        let entries = try SystemLog.entries(in: Data([line(tccd, #"one\n    \"two\""#), end, ""].joined(separator: "\n").utf8))
        let entry = try #require(entries.first)
        #expect(entries.count == 1)
        #expect(entry.process == "tccd")
        #expect(entry.pid == 409)
        #expect(entry.thread == 7410)
        #expect(entry.path == "/System/Library/PrivateFrameworks/TCC.framework/Support/tccd")
        #expect(entry.message == "one\n    \"two\"")
        #expect(abs(entry.date.timeIntervalSince1970 - 1_798_548_986.894) < 0.002)
    }

    /// By the detector's own clock, whatever the time of day was.
    @Test func theUptimeIsReadForThisBootOnly() throws {
        let stamped = line(tccd, "one").replacing("{\"timezoneName\"", with: "{\"bootUUID\":\"BOOT\",\"machTimestamp\":\(mach_continuous_time()),\"timezoneName\"")
        let output = Data((stamped + "\n" + end).utf8)
        let uptime = try #require(try SystemLog.entries(in: output, boot: "BOOT").first?.uptime)
        let now = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        #expect(uptime <= now && uptime > now - 60)
        #expect(try SystemLog.entries(in: output, boot: "OTHER").map(\.uptime) == [nil])
    }

    @Test(arguments: [#"\/tmp\/tccd"#, #"\/System\/Volumes\/Data\/tmp\/tccd"#])
    func aProgramWithTheNameOfOneOfMacOSsIsIgnored(_ path: String) throws {
        #expect(try SystemLog.entries(in: Data((line(path, "one") + "\n" + end).utf8)) == [])
    }

    @Test func outputWithoutItsEndIsAnError() {
        #expect(throws: LogError.incomplete) { try SystemLog.entries(in: Data(line(tccd, "one").utf8)) }
        #expect(throws: LogError.incomplete) { try SystemLog.entries(in: Data()) }
    }

    /// The seconds are the only part that ever changes.
    @Test func argumentsAreFixed() {
        #expect(SystemLog.arguments(last: 30).prefix(6) == ["show", "--last", "30s", "--info", "--style", "ndjson"])
        #expect(SystemLog.arguments(last: -5)[2] == "1s")
    }
}

@Suite struct CommandOutputTests {
    private func shell(_ script: String, timeout: TimeInterval = 10, limit: Int = 1000) throws -> String {
        String(decoding: try CommandOutput.run("/bin/sh", ["-c", script], timeout: timeout, limit: limit), as: UTF8.self)
    }

    /// Whoever ends the group of this process ends the child too.
    @Test func theChildStaysInTheGroup() throws {
        #expect(try shell("ps -o pgid= -p $$").trimmingCharacters(in: .whitespacesAndNewlines) == "\(getpgrp())")
    }

    @Test func theEnvironmentIsFixed() throws {
        #expect(try shell("echo $PATH $LC_ALL $HOME; echo error >&2") == "/usr/bin:/bin:/usr/sbin:/sbin C\n")
    }

    @Test func aFailureIsAnError() {
        #expect(throws: LogError.failed(3)) { try shell("exit 3") }
        #expect(throws: LogError.failed(137)) { try shell("kill -9 $$") }
        #expect(throws: LogError.tooMuch) { try shell("yes") }
        #expect(throws: LogError.notStarted(ENOENT)) { try CommandOutput.run("/nonexistent", [], timeout: 1, limit: 1) }
    }

    @Test(arguments: ["sleep 30", "exec >&-; sleep 30", "trap '' TERM; sleep 30"])
    func aSlowProgramIsEnded(_ script: String) {
        let start = ContinuousClock.now
        #expect(throws: LogError.timedOut) { try shell(script, timeout: 0.3) }
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
