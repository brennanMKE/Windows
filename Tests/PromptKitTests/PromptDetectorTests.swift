import Foundation
import Testing
import WindowKit
@testable import PromptKit

/// Rules of the detector that no sample shows, with windows, log and processes made up.
@Suite struct PromptDetectorTests {
    private final class Screen: @unchecked Sendable {
        var windows: [WindowInfo]? = []
    }

    private let clock = Clock(PromptLogTests.start)
    private let screen = Screen()
    private let log = RecordedLog()
    private let processes = ProcessTable([
        RunningProcess(pid: 100, parent: 1, start: 1, path: "/System/Library/CoreServices/UserNotificationCenter.app/Contents/MacOS/UserNotificationCenter"),
        RunningProcess(pid: 400, parent: 1, start: 1, path: nil),
        RunningProcess(pid: 10, parent: 1, start: 1, path: "/Applications/A"),
        RunningProcess(pid: 20, parent: 1, start: 1, path: "/Applications/B"),
    ])

    private func detector() -> PromptDetector {
        let screen = screen, clock = clock
        return PromptDetector(screen: { screen.windows.map { ScreenView(windows: $0) } }, log: log, processes: processes, severalUsers: { _ in false },
                              now: { clock.date }, uptime: { clock.tick() })
    }

    private func entry(_ message: String, thread: UInt64 = 1, process: String = "tccd") -> LogEntry {
        LogEntry(date: clock.date, uptime: clock.uptime, process: process, pid: 400, thread: thread, message: message)
    }

    private func ask(_ id: String, _ service: String, _ name: String, _ pid: Int) -> [LogEntry] {
        [entry(PromptLogTests.attribution(id, PromptLogTests.tccd(name, pid, role: "requesting="))),
         entry(PromptLogTests.prompting(id, service, name, pid))]
    }

    private func readAll(_ detector: inout PromptDetector) throws {
        for _ in 0..<100 {
            _ = try detector.look()
            if detector.wantsLog { detector.readLog() }
        }
    }

    @Test func theLogIsReadOnlyWhileAPromptIsUnknown() throws {
        var detector = detector()
        _ = try detector.look()
        #expect(!detector.wantsLog)
        detector.readLog()
        #expect(log.reads == [])

        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        screen.windows = [window()]
        #expect(try detector.look().map(\.confidence) == [.possible])
        detector.readLog()
        let prompt = try #require(try detector.look().first)
        #expect(prompt.kind == .camera)
        #expect(prompt.confidence == .certain)
        #expect(prompt.accessing?.pid == 10)
        try readAll(&detector)
        #expect(log.reads.count == 1)
    }

    /// An ordinary alert can stay for days.
    @Test func theLogIsNotReadForever() throws {
        var detector = detector()
        _ = try detector.look()
        screen.windows = [window()]
        try readAll(&detector)
        #expect(log.reads.count == PromptDetector.newWindowReads.count)
        #expect(try detector.look().map(\.kind) == [.privacy])
        #expect(try detector.look().map(\.confidence) == [.possible])
    }

    @Test func aLogThatFailsHidesNothing() throws {
        log.error = .timedOut
        screen.windows = [window(), window(id: 2, bundleID: "com.apple.SecurityAgent", layer: 1000)]
        processes.processes[100] = nil
        var detector = detector()
        #expect(try detector.check().map(\.kind) == [.privacy, .keychainOrPassword])
        #expect(detector.logError as? LogError == .timedOut)
    }

    @Test func noWindowListIsNotAnEmptyOne() {
        screen.windows = nil
        var detector = detector()
        #expect(throws: PromptDetector.Failure.noWindowList) { try detector.look() }
    }

    @Test func anotherProgramWithTheBundleIDIsNoPrompt() throws {
        processes.processes[100]?.path = "/tmp/Fake.app/Contents/MacOS/Fake"
        screen.windows = [window()]
        var detector = detector()
        #expect(try detector.look() == [])
    }

    /// The alert and the prompt look the same, and nothing tells which window is which.
    @Test func ofAnAlertAndAPromptNoneIsNamed() throws {
        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        screen.windows = [window(id: 1), window(id: 2)]
        var detector = detector()
        #expect(try detector.check().map(\.confidence) == [.possible, .possible])
        #expect(try detector.look().allSatisfy { $0.kind == .privacy && $0.accessing == nil })
    }

    /// The one that was there before the request cannot be its window.
    @Test func anOlderAlertDoesNotGetTheName() throws {
        screen.windows = [window(id: 1)]
        var detector = detector()
        _ = try detector.check()
        clock.advance(60)
        _ = try detector.look()
        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        screen.windows = [window(id: 1), window(id: 2)]
        try readAll(&detector)
        #expect(try detector.look().map(\.kind) == [.privacy, .camera])
    }

    /// Whichever of the two it is, the common part is true.
    @Test func ofTwoRequestsForOneWindowOnlyTheCommonPartIsTold() throws {
        log.recorded = ask("10.1", "kTCCServiceAppleEvents", "A", 10)
            + [entry("Local network preference not yet set, prompting for B (com.example.b)", process: "nehelper")]
        screen.windows = [window()]
        var detector = detector()
        let prompt = try #require(try detector.check().first)
        #expect(prompt.confidence == .certain)
        #expect(prompt.kind == .privacy)
        #expect(prompt.permission == nil)
        #expect(prompt.accessing == nil)
        #expect(prompt.responsible == nil)
    }

    /// As when macOS corrects the clock after a start. The request then has a later time of
    /// day than the first look at its window, or a much earlier one.
    @Test(arguments: [-60.0, 60, 3600]) func aClockThatIsSetDoesNotHideTheName(_ seconds: Double) throws {
        for isNew in [true, false] {
            var detector = detector()
            if isNew {
                screen.windows = []
                _ = try detector.look()
            }
            log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
            clock.set(by: seconds)
            screen.windows = [window()]
            #expect(try detector.check().map(\.kind) == [.camera])
        }
    }

    /// The time of day would allow it, and the time that passed does not.
    @Test func aClockThatIsSetGivesNoAlertAName() throws {
        screen.windows = [window()]
        var detector = detector()
        _ = try detector.look()
        clock.advance(5)
        clock.set(by: -60)
        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        try readAll(&detector)
        #expect(try detector.look().map(\.confidence) == [.possible])
    }

    /// The clock is set back before the request or after it, and the program is older than both.
    @Test(arguments: [true, false]) func aClockThatIsSetTakesNoStartAway(_ isBefore: Bool) throws {
        let start = Int64(clock.date.timeIntervalSince1970 * 1_000_000)
        processes.processes[10] = RunningProcess(pid: 10, parent: 1, start: start, path: "/Applications/A",
                                                 startUptime: clock.uptime...clock.uptime)
        clock.advance(5)
        if isBefore { clock.set(by: -60) }
        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        if !isBefore { clock.set(by: -60) }
        screen.windows = [window()]
        var detector = detector()
        #expect(try detector.check().map(\.accessing?.start) == [start])
    }

    /// A PID that was taken over after the request. The clock was set back, so its start seems older.
    @Test func aClockThatIsSetHidesNoReusedPID() throws {
        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        clock.set(by: -60)
        clock.advance(5)
        processes.processes[10] = RunningProcess(pid: 10, parent: 1, start: Int64(clock.date.timeIntervalSince1970 * 1_000_000), path: "/Applications/A")
        screen.windows = [window()]
        var detector = detector()
        let prompt = try #require(try detector.check().first)
        #expect(prompt.kind == .camera && prompt.accessing?.name == "A")
        #expect(prompt.accessing?.start == nil && prompt.accessing?.parents == nil)
    }

    /// The log does not always say that a request has ended.
    @Test func aRequestWhoseWindowIsGoneIsNotUsedAgain() throws {
        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        var detector = detector()
        _ = try detector.look()
        screen.windows = [window(id: 1)]
        try readAll(&detector)
        #expect(try detector.look().map(\.kind) == [.camera])
        screen.windows = [window(id: 2)]
        try readAll(&detector)
        #expect(try detector.look().map(\.kind) == [.privacy])
    }

    /// All that is kept of prompts that are gone, however many there were.
    @Test func onlySomeFinishedRequestsAreRemembered() throws {
        var detector = detector()
        _ = try detector.look()
        for number in 1...250 {
            clock.advance(60)
            log.recorded = ask("10.\(number)", "kTCCServiceCamera", "A", 10)
            screen.windows = [window(id: UInt32(number))]
            _ = try detector.look()
            detector.readLog()
            #expect(try detector.look().map(\.kind) == [.camera])
            screen.windows = []
            #expect(try detector.look() == [])
            #expect(detector.finished.count == min(number, PromptDetector.mostFinished))
        }
    }

    @Test func aRequestWhoseKeeperHasEndedIsNotOpen() throws {
        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        processes.processes[400] = nil
        screen.windows = [window()]
        var detector = detector()
        #expect(try detector.check().map(\.kind) == [.privacy])
    }

    /// The program returns at once, and the prompt stays.
    @Test func anAccessibilityPromptOutlastsItsProgram() throws {
        log.recorded = [LogEntry(date: clock.date, process: "tool", pid: 30, thread: 1, path: "/tmp/tool", message:
            "[0x1] activating connection: mach=true listener=false peer=false name=com.apple.universalaccessAuthWarn")]
        screen.windows = [window(bundleID: "com.apple.accessibility.universalAccessAuthWarn", layer: 0)]
        processes.processes[100] = nil
        var detector = detector()
        let prompt = try #require(try detector.check().first)
        #expect(prompt.accessing == PromptProcess(pid: 30, name: "tool", path: "/tmp/tool"))
    }

    /// The window is the same for three kinds, so without the log none of them is claimed.
    @Test func theWarningsWindowAloneGivesNoKind() throws {
        screen.windows = [window(bundleID: "com.apple.accessibility.universalAccessAuthWarn", layer: 0)]
        var detector = detector()
        let prompt = try #require(try detector.check().first)
        #expect(prompt.kind == .privacy)
        #expect(prompt.confidence == .certain)
        #expect(prompt.permission == nil)
        #expect(prompt.accessing == nil)
    }

    /// The log never says that such a request has ended, so an older one may still be there.
    @Test func twoKindsForOneWarningGiveNeither() throws {
        func check(_ id: String, _ service: String) -> [LogEntry] {
            [PromptLogTests.context(id, service), PromptLogTests.warning].map {
                LogEntry(date: clock.date, process: "tccd", pid: 400, thread: 1, message: $0)
            }
        }
        log.recorded = check("10.1", "kTCCServiceScreenCapture") + check("11.1", "kTCCServiceListenEvent")
        screen.windows = [window(bundleID: "com.apple.accessibility.universalAccessAuthWarn", layer: 0)]
        var other = detector()
        #expect(try other.check().map(\.kind) == [.privacy])
        #expect(try other.check().map(\.permission) == [nil])
        log.recorded = check("10.1", "kTCCServiceScreenCapture") + check("11.1", "kTCCServiceScreenCapture")
        var same = detector()
        #expect(try same.check().map(\.kind) == [.screenRecording])
    }

    /// What was read while the command ran stays when it has ended.
    @Test func theProcessIsKeptAfterItsEnd() throws {
        log.recorded = ask("10.1", "kTCCServiceCamera", "A", 10)
        screen.windows = [window()]
        var detector = detector()
        let before = try detector.check()
        #expect(before.first?.accessing?.start == 1)
        processes.processes[10] = nil
        try readAll(&detector)
        #expect(try detector.look() == before)
    }

    @Test func aLineThatComesLaterIsFound() throws {
        var detector = detector()
        _ = try detector.look()
        let late = ask("10.1", "kTCCServiceCamera", "A", 10)
        screen.windows = [window()]
        _ = try detector.look()
        detector.readLog()
        #expect(try detector.look().map(\.kind) == [.privacy])
        log.recorded = late
        try readAll(&detector)
        #expect(try detector.look().map(\.kind) == [.camera])
    }
}
