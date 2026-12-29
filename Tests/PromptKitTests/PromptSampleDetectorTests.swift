import Foundation
import PromptSamples
import Testing
import WindowKit
@testable import PromptKit

/// The detector on what macOS really showed and logged.
@Suite struct PromptSampleDetectorTests {
    /// A detector that sees one state of a sample, right after its last log line.
    private func check(_ sample: PromptSample, _ file: String, _ logs: [String], withInfo: Bool = true) throws -> [Prompt] {
        let entries = try logs.flatMap { try sample.entries($0, withInfo: withInfo) }
        let now = (entries.last?.date ?? .now) + 1
        let windows = try sample.windows(file)
        let clock = Clock(now)
        var detector = PromptDetector(
            screen: { ScreenView(windows: windows) }, log: RecordedLog(entries), processes: try sample.processes(),
            now: { clock.date }, uptime: { clock.tick() })
        return try detector.check()
    }

    private func check(_ prompt: Prompt, _ expected: PromptSample.Prompt) {
        #expect(prompt.kind.rawValue == expected.kind)
        #expect(prompt.confidence == .certain)
        let program = prompt.responsible ?? prompt.accessing
        // A path in the sample can give the name of the program, and an ID always ends in it.
        func name(_ process: PromptProcess?) -> String? {
            process.map { $0.name ?? $0.identifier.flatMap { $0.split(separator: ".").last.map(String.init) } ?? "" }
        }
        #expect(name(program) == expected.program)
        if expected.kind == "local-network" {
            #expect(prompt.accessing == nil)
        } else {
            #expect(name(prompt.accessing) == expected.accessing)
            #expect(prompt.accessing?.start != nil)
        }
        if ["keychain", "password", "gatekeeper"].contains(expected.kind) {
            #expect(prompt.responsible == nil)
            #expect(prompt.requesting == nil)
        }
    }

    @Test(arguments: PromptSample.all.filter { !$0.facts.prompts.isEmpty && !$0.name.hasSuffix("reminder") })
    func everyPromptIsNamed(_ sample: PromptSample) throws {
        let prompts = try check(sample, "windows.json", ["raised.log"])
        #expect(prompts.count == sample.facts.prompts.count)
        for (prompt, expected) in zip(prompts, sample.facts.prompts) {
            // A copy of FileMerge, and only the running process would tell its file's name.
            if sample.name.hasSuffix("gatekeeper-first-open") {
                #expect(prompt.accessing?.identifier == "com.apple.FileMerge")
            } else {
                check(prompt, expected)
            }
        }
    }

    /// Those that follow when the first is gone. The log then also has its end.
    @Test(arguments: PromptSample.all.filter { !$0.facts.promptsAfter.isEmpty })
    func theNextPromptIsNamed(_ sample: PromptSample) throws {
        let prompts = try check(sample, "windows-after.json", ["raised.log", "ended.log"])
        #expect(prompts.count == sample.facts.promptsAfter.count)
        for (prompt, expected) in zip(prompts, sample.facts.promptsAfter) { check(prompt, expected) }
    }

    /// Lines about other prompts are in some of these logs.
    @Test(arguments: PromptSample.all.filter { $0.facts.prompts.isEmpty })
    func noControlIsACertainPrompt(_ sample: PromptSample) throws {
        let prompts = try check(sample, "windows.json", ["raised.log"])
        #expect(prompts.allSatisfy { $0.confidence == .possible && $0.kind == .privacy && $0.responsible == nil })
        #expect(prompts.count == (sample.name.hasSuffix("control-system-alert") ? 1 : 0))
    }

    /// Without the log, everything is still reported.
    @Test(arguments: PromptSample.all)
    func withoutALogEveryPromptIsStillThere(_ sample: PromptSample) throws {
        let windows = try sample.windows()
        var detector = PromptDetector(screen: { ScreenView(windows: windows) }, log: RecordedLog(), processes: ProcessTable())
        #expect(try detector.check(limit: 0) == Prompt.prompts(in: windows))
    }

    /// macOS drops the lines marked Info after a few minutes.
    @Test(arguments: ["unlocked/contacts", "unlocked/camera", "unlocked/desktop", "unlocked/keychain", "locked/calendar"])
    func theKindNeedsNoInfoLines(_ name: String) throws {
        let sample = try #require(PromptSample.all.first { $0.name.hasSuffix(name) })
        let whole = try check(sample, "windows.json", ["raised.log"])
        #expect(try sample.entries("raised.log", withInfo: false).count < sample.entries("raised.log").count)
        let prompts = try check(sample, "windows.json", ["raised.log"], withInfo: false)
        #expect(prompts == whole)
    }

    /// The item's name is in securityd's line, and must stay there.
    @Test func theNameOfAKeychainItemIsNotPassedOn() throws {
        for sample in PromptSample.all where sample.name.contains("/keychain") {
            #expect(try sample.text("raised.log").contains("PromptLab.sample"))
            let prompts = try check(sample, "windows.json", ["raised.log"])
            #expect(!"\(prompts)".contains("PromptLab.sample"))
        }
    }
}

/// A clock that goes on by itself, so that nothing in a test has to wait.
final class Clock: @unchecked Sendable {
    private(set) var date: Date
    private(set) var uptime: TimeInterval = 1000

    init(_ date: Date) { self.date = date }

    func tick() -> TimeInterval {
        advance(0.5)
        return uptime
    }

    func advance(_ seconds: TimeInterval) {
        date += seconds
        uptime += seconds
    }

    /// Someone sets the time of day.
    func set(by seconds: TimeInterval) { date += seconds }
}
