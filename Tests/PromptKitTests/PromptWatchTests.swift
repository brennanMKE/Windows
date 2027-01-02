import Foundation
import Testing
import WindowKit
@testable import PromptKit

/// The events for sequences of window lists. Every line goes through `EventReader`.
@Suite struct PromptWatchTests {
    /// A detector and a watch over a screen, a log and processes that a test makes up.
    private final class Run: @unchecked Sendable {
        let clock = Clock(PromptLogTests.start)
        let log = RecordedLog()
        let processes = ProcessTable([
            RunningProcess(pid: 100, parent: 1, start: 1_000, path: nil),
            RunningProcess(pid: 200, parent: 1, start: 2_000, path: nil),
            RunningProcess(pid: 400, parent: 1, start: 1_000, path: nil),
            RunningProcess(pid: 5, parent: 1, start: 5_000, path: "/Applications/Host.app/Contents/MacOS/Host"),
            RunningProcess(pid: 10, parent: 5, start: 10_000, path: "/usr/local/bin/tool"),
        ])
        var view: ScreenView? = ScreenView(windows: [])
        var reader = EventReader()
        private var detector: PromptDetector!
        private var watch = PromptWatch(bootSession: "BOOT")

        init() { restart() }

        /// As if promptwatch was started again. The reader goes on.
        func restart() {
            detector = PromptDetector(screen: { [unowned self] in view }, log: log, processes: processes, severalUsers: { _ in false },
                                      now: { [clock] in clock.date }, uptime: { [clock] in clock.tick() })
            watch = PromptWatch(bootSession: "BOOT")
        }

        func show(_ windows: [WindowInfo], locked: Bool = false, session: ScreenSession = .inFront) {
            let desktop = window(id: 7, pid: 70, bundleID: "com.apple.finder", layer: 0)
            view = ScreenView(windows: windows + [desktop], isLocked: locked, session: session)
        }

        /// One look, as the tool does it.
        func look() throws -> [[String: Any]] {
            let prompts = try? detector.look()
            return try watch.events(for: prompts, gap: detector.gap, at: clock.date).map { event in
                let line = try event.line()
                #expect(line.last == UInt8(ascii: "\n"))
                try reader.read(String(decoding: line.dropLast(), as: UTF8.self))
                return try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
            }
        }

        func readLog() { detector.readLog() }
        func beginRead() -> PromptDetector.LogRead? { detector.nextRead() }
        func endRead(_ read: PromptDetector.LogRead) throws {
            detector.finish(read, with: .success(LogFindings(try log.entries(last: read.seconds))))
        }

        /// The log says that tool, which Host started, asks for the camera.
        func logCamera() {
            log.recorded = [
                "AUTHREQ_ATTRIBUTION: msgID=1.1, attribution={responsible={TCCDProcess: identifier=com.example.host, pid=5, auid=501, euid=501, binary_path=/Applications/Host.app/Contents/MacOS/Host}, requesting={TCCDProcess: identifier=tool, pid=10, auid=501, euid=501, binary_path=/usr/local/bin/tool}, }",
                "AUTHREQ_PROMPTING: msgID=1.1, service=kTCCServiceCamera, subject=Sub:{com.example.host}Resp:{TCCDProcess: identifier=com.example.host, pid=5, auid=501, euid=501, binary_path=/Applications/Host.app/Contents/MacOS/Host}",
            ].map { LogEntry(date: clock.date, process: "tccd", pid: 400, thread: 1, message: $0) }
        }
    }

    private let run = Run()
    private let alert = window(id: 1), password = window(id: 2, pid: 200, bundleID: "com.apple.SecurityAgent", layer: 1000)

    private func names(_ events: [[String: Any]]) -> [String] { events.map { $0["event"] as! String } }

    @Test func aPromptAppearsIsNamedAndClears() throws {
        #expect(names(try run.look()) == ["ready"])
        #expect(names(try run.look()) == [])
        run.logCamera()
        run.show([alert])
        let appeared = try #require(try run.look().first)
        #expect(appeared["event"] as? String == "appeared")
        #expect(appeared["kind"] as? String == "privacy")
        #expect(appeared["confidence"] as? String == "possible")
        #expect(appeared["state"] as? String == "visible")
        #expect(appeared["accessing"] == nil)
        #expect(appeared["window"] as? NSDictionary == ["number": 1, "ownerPid": 100, "ownerStart": 1000])

        run.readLog()
        let events = try run.look()
        #expect(names(events) == ["updated"])
        // Only what has changed, and changed processes whole.
        #expect(Set(events[0].keys) == ["v", "event", "time", "id", "kind", "confidence", "permission", "accessing", "requesting", "responsible"])
        #expect(events[0]["kind"] as? String == "camera")
        #expect(events[0]["accessing"] as? NSDictionary == [
            "pid": 10, "start": 10_000, "name": "tool", "path": "/usr/local/bin/tool", "identifier": "tool",
            "parents": [["pid": 5, "start": 5_000]],
        ])
        #expect((events[0]["responsible"] as? [String: Any])?["name"] as? String == "Host")
        #expect(names(try run.look()) == [])

        run.show([])
        let cleared = try run.look()
        #expect(names(cleared) == ["cleared"])
        #expect(Set(cleared[0].keys) == ["v", "event", "time", "id"])
        #expect(cleared[0]["id"] as? String == appeared["id"] as? String)
        #expect(names(try run.look()) == [])
        #expect(run.reader.open.isEmpty)
    }

    @Test func anOpenPromptIsListedBeforeReady() throws {
        run.show([alert, password])
        let events = try run.look()
        #expect(names(events) == ["appeared", "appeared", "ready"])
        #expect(events.last?["complete"] == nil)
        #expect(events[1]["kind"] as? String == "keychain-or-password")
    }

    @Test func aRestartKeepsTheID() throws {
        run.show([alert])
        let first = try run.look()[0]["id"] as? String
        run.restart()
        let events = try run.look()
        #expect(names(events) == ["appeared", "ready"])
        #expect(events[0]["id"] as? String == first)
    }

    @Test func aPromptThatReplacesAnotherIsANewOne() throws {
        run.show([alert])
        _ = try run.look()
        run.show([window(id: 3)])
        let events = try run.look()
        #expect(names(events) == ["cleared", "appeared"])
        #expect(events[0]["id"] as? String != events[1]["id"] as? String)
    }

    @Test func twoPromptsAreTrackedApart() throws {
        _ = try run.look()
        run.show([alert, password])
        #expect(names(try run.look()) == ["appeared", "appeared"])
        run.show([password])
        #expect(names(try run.look()) == ["cleared"])
        #expect(run.reader.open.values.map { $0["kind"] as? String } == ["keychain-or-password"])
    }

    /// Everything stays in the list, as on macOS 26. The lock alone changes no prompt.
    @Test func aLockThatHidesNothing() throws {
        run.show([alert])
        _ = try run.look()
        run.show([alert], locked: true)
        #expect(names(try run.look()) == [])
        run.show([alert, password], locked: true)
        #expect(names(try run.look()) == ["appeared"])
        run.show([alert, password])
        #expect(names(try run.look()) == ["appeared", "appeared", "ready"])
        #expect(run.reader.isComplete)
        #expect(names(try run.look()) == [])
    }

    /// As in the fourth step of sample-events.jsonl.
    @Test func aLockThatHidesPromptsMakesThemUnknown() throws {
        run.show([alert, password])
        _ = try run.look()
        run.view = ScreenView(windows: [], isLocked: true)
        let events = try run.look()
        #expect(names(events) == ["updated", "updated"])
        #expect(events.allSatisfy { Set($0.keys) == ["v", "event", "time", "id", "state", "reason"] })
        #expect(events.allSatisfy { $0["state"] as? String == "unknown" && $0["reason"] as? String == "screen-locked" })
        #expect(names(try run.look()) == [])

        run.show([alert])
        #expect(names(try run.look()) == ["updated"], "one is back, and the other may follow")
        run.clock.advance(PromptDetector.settling)
        let after = try run.look()
        #expect(names(after) == ["appeared", "ready"])
        #expect(after[1]["complete"] == nil)
        #expect(run.reader.open.count == 1)
    }

    /// Its `appeared` can be the line before the listing, so silence would not tell.
    @Test func aVisiblePromptThatEndsWithTheUnlockClears() throws {
        _ = try run.look()
        run.show([alert], locked: true)
        #expect(names(try run.look()) == ["appeared"])
        run.show([password])
        #expect(names(try run.look()) == ["cleared", "appeared", "ready"])
        #expect(run.reader.open.count == 1)
    }

    @Test func aPromptThatEndsWhileTheRestartedWatcherIsAwayIsNotListed() throws {
        run.show([alert, password])
        _ = try run.look()
        run.restart()
        run.show([password])
        #expect(names(try run.look()) == ["appeared", "ready"])
        #expect(run.reader.open.count == 1)
    }

    @Test func aPromptThatIsAnsweredBehindTheLockClears() throws {
        run.show([alert], locked: true)
        let start = try run.look()
        #expect(names(start) == ["appeared", "ready"])
        #expect(start[1]["complete"] as? Bool == false)
        #expect(start[1]["reason"] as? String == "screen-locked")
        run.clock.advance(60)
        _ = try run.look()
        run.show([], locked: true)
        #expect(names(try run.look()) == ["cleared"])
    }

    @Test func blindIsToldOnceAndThenAllIsListedAgain() throws {
        run.show([alert, password])
        let before = try run.look()
        run.view = nil
        let blind = try run.look()
        #expect(names(blind) == ["blind"])
        #expect(blind[0]["reason"] as? String == "cannot-list-windows")
        #expect(names(try run.look()) == [])
        run.show([alert])
        let after = try run.look()
        #expect(names(after) == ["appeared", "ready"])
        #expect(after[0]["id"] as? String == before[0]["id"] as? String)
        #expect(after[0]["firstSeen"] as? String == before[0]["firstSeen"] as? String)
        #expect(run.reader.open.count == 1)
    }

    @Test func aStartWithoutAWindowListIsBlind() throws {
        run.view = nil
        #expect(names(try run.look()) == ["blind"])
        run.show([])
        #expect(names(try run.look()) == ["ready"])
    }

    // MARK: - Other sessions

    private func isIncomplete(_ event: [String: Any]?, _ reason: String) -> Bool {
        event?["event"] as? String == "ready" && event?["complete"] as? Bool == false && event?["reason"] as? String == reason
    }

    /// As in the VM: macOS ends the privacy prompt and keeps the password prompt.
    @Test func aSwitchToAnotherSessionIsTold() throws {
        run.show([alert, password])
        let before = try run.look()
        run.show([password], session: .behind)
        let events = try run.look()
        #expect(names(events) == ["cleared", "blind", "appeared", "ready"])
        #expect(events[0]["id"] as? String == before[0]["id"] as? String)
        #expect(events[1]["reason"] as? String == "session-not-in-front")
        #expect(events[2]["id"] as? String == before[1]["id"] as? String)
        #expect(events[2]["state"] as? String == "visible")
        #expect(isIncomplete(events[3], "session-not-in-front"))
        #expect(names(try run.look()) == [])

        // Its own prompts are still seen.
        run.show([], session: .behind)
        #expect(names(try run.look()) == ["cleared"])
        let next = window(id: 9, pid: 200, bundleID: "com.apple.SecurityAgent", layer: 1000)
        run.show([next], session: .behind)
        #expect(names(try run.look()) == ["appeared"])

        run.show([next])
        let after = try run.look()
        #expect(names(after) == ["appeared", "ready"])
        #expect(after[1]["complete"] == nil)
        #expect(run.reader.isComplete && run.reader.open.count == 1)
    }

    @Test func aStartBehindAnotherSessionIsIncomplete() throws {
        run.show([], session: .behind)
        let events = try run.look()
        #expect(names(events) == ["ready"])
        #expect(isIncomplete(events.first, "session-not-in-front"))
    }

    /// `SecurityAgent` draws the login window, at layer 0.
    @Test func theLoginWindowIsNoPrompt() throws {
        let login = window(id: 5, pid: 200, bundleID: "com.apple.SecurityAgent", layer: 0)
        run.show([login], session: .loginWindow)
        let events = try run.look()
        #expect(names(events) == ["ready"])
        #expect(isIncomplete(events.first, "login-window"))
        run.show([])
        #expect(names(try run.look()) == ["ready"])
        #expect(run.reader.isComplete)
        run.show([login], session: .loginWindow)
        #expect(names(try run.look()) == ["blind", "ready"])
    }

    /// A lock had hidden it, and its program ended with the switch. The listing is not
    /// complete, so it does not say that the prompt is gone.
    @Test func aHiddenPromptThatEndsWithTheSwitchClears() throws {
        run.show([alert])
        _ = try run.look()
        run.view = ScreenView(windows: [], isLocked: true)
        _ = try run.look()
        run.processes.processes[100] = nil
        run.show([], session: .behind)
        #expect(names(try run.look()) == ["cleared", "blind", "ready"])
        #expect(run.reader.open.isEmpty)
    }

    // MARK: - A slow log

    /// Nothing waits for a read, and its result still finds its prompt.
    @Test func promptsComeAndGoDuringARead() throws {
        _ = try run.look()
        run.logCamera()
        run.show([alert])
        _ = try run.look()
        let read = try #require(run.beginRead())
        run.show([alert, password])
        #expect(names(try run.look()) == ["appeared"])
        run.show([alert])
        #expect(names(try run.look()) == ["cleared"])
        try run.endRead(read)
        let events = try run.look()
        #expect(names(events) == ["updated"])
        #expect(events[0]["kind"] as? String == "camera")
    }

    /// The prompt that was read about is gone, and the next one is not taken for it.
    @Test func aReadDoesNotNameAPromptThatCameLater() throws {
        _ = try run.look()
        run.logCamera()
        run.show([alert])
        _ = try run.look()
        let read = try #require(run.beginRead())
        run.show([window(id: 3)])
        _ = try run.look()
        try run.endRead(read)
        #expect(names(try run.look()) == [])
        #expect(run.reader.open.values.map { $0["confidence"] as? String } == ["possible"])
    }

    // MARK: - Limits

    @Test func theLongestLineFits() throws {
        // A quote and a control character take two and six bytes in JSON.
        let text = String(repeating: "\"\u{1}é\u{202E}", count: 5000)
        func process(parents: Bool) -> PromptProcess {
            PromptProcess(pid: .max, start: .max, name: text, identifier: text,
                          path: "/" + String(repeating: "\u{1}", count: 2047),
                          parents: parents ? Array(repeating: .init(pid: .max, start: .max), count: 64) : nil,
                          parentsComplete: parents ? false : nil)
        }
        let prompt = Prompt(windowID: .max, ownerPID: .max, ownerStart: .max, kind: .keychainOrPassword, confidence: .possible,
                            permission: text, accessing: process(parents: true), requesting: process(parents: false),
                            responsible: process(parents: false))
        var watch = PromptWatch(bootSession: "BOOT"), reader = EventReader()
        let line = try #require(try watch.events(for: [prompt], gap: nil, at: .now).first).line()
        #expect(line.count > 30_000)
        try reader.read(String(decoding: line.dropLast(), as: UTF8.self))
        var long = prompt
        long.accessing?.path = String(repeating: "a", count: 2049)
        #expect(try PromptWatch(bootSession: "B").copy { $0.events(for: [long], gap: nil, at: .now)[0].accessing?.path } == nil)
    }

    @Test func aNameIsPlainText() {
        #expect(PromptWatch.plain("Good\u{202E}\n App\u{2028}", 128) == "Good App")
        #expect(PromptWatch.plain("👩‍👩‍👧 é", 128) == "👩‍👩‍👧 é")
        // Never half a character.
        #expect(PromptWatch.plain(String(repeating: "é", count: 100), 129) == String(repeating: "é", count: 64))
    }

    /// The document gives this example, so that others can check an ID.
    @Test func theIDIsAsDocumented() {
        let prompt = Prompt(windowID: 4711, ownerPID: 402, ownerStart: 1_798_470_000_000_000, kind: .privacy, confidence: .possible)
        let id = PromptWatch.id(of: prompt, bootSession: "4F2C5C1E-8E0B-4C53-9A67-0D3E5B1C7A21")
        #expect(id == "p-c8482d8d3f01")
    }

    @Test func eachPartOfTheIDCounts() {
        var ids: Set<String> = []
        for boot in ["A", "B"] {
            for (window, pid, start) in [(1, 1, 1), (2, 1, 1), (1, 2, 1), (1, 1, 2), (1, 11, 1), (11, 1, 1)] as [(UInt32, Int32, Int64)] {
                ids.insert(PromptWatch.id(of: Prompt(windowID: window, ownerPID: pid, ownerStart: start, kind: .privacy,
                                                     confidence: .possible), bootSession: boot))
            }
        }
        #expect(ids.count == 12)
    }

    @Test func thisMacHasABootSession() {
        #expect(UUID(uuidString: PromptWatch.currentBootSession()) != nil)
    }

    /// A day of looks, a prompt every ten minutes. What is kept must not grow.
    @Test func nothingPilesUp() throws {
        _ = try run.look()
        for round in 0..<144 {
            run.show([window(id: UInt32(100 + round))])
            #expect(names(try run.look()) == ["appeared"])
            run.readLog()
            for _ in 0..<600 { #expect(try run.look().isEmpty) }
            run.show([])
            #expect(names(try run.look()) == ["cleared"])
        }
        #expect(run.reader.open.isEmpty)
    }

    // MARK: - The samples that others test with

    private static let samples = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appending(path: "../../issues").standardized

    private func lines(_ file: String) throws -> [String] {
        try String(contentsOf: Self.samples.appending(path: file), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    @Test func theSampleEventsFitTheFormat() throws {
        var reader = EventReader(), sizes: [Int] = []
        for line in try lines("0024/sample-events.jsonl") {
            try reader.read(line)
            sizes.append(reader.open.count)
        }
        #expect(sizes == [1, 1, 2, 2, 1, 2, 2, 2, 2, 1, 1, 0, 0])
    }

    @Test func theSampleEventsForConfidenceFitTheFormat() throws {
        var reader = EventReader(), sizes: [Int] = []
        for line in try lines("0024/sample-events-confidence.jsonl") {
            try reader.read(line)
            sizes.append(reader.open.count)
        }
        #expect(sizes == [0, 1, 1, 0, 1, 0, 1, 0])
        #expect(reader.isReady && reader.isComplete)
    }

    @Test func theSampleEventsForSessionsFitTheFormat() throws {
        var reader = EventReader(), sizes: [Int] = []
        for line in try lines("0026/sample-events-sessions.jsonl") {
            try reader.read(line)
            sizes.append(reader.open.count)
        }
        #expect(sizes == [0, 1, 1, 2, 2, 1, 1, 1, 1, 0, 1, 1, 1, 1, 0, 0, 0, 0])
        #expect(reader.isReady && reader.isComplete)
    }

    @Test func theSampleEventsForNewKindsFitTheFormat() throws {
        var reader = EventReader(), sizes: [Int] = []
        for line in try lines("0040/sample-events-kinds.jsonl") {
            try reader.read(line)
            sizes.append(reader.open.count)
        }
        #expect(sizes == [0, 1, 1, 0, 1, 1, 0])
        #expect(reader.isReady && reader.isComplete)
    }

    /// The same steps, without the names of programs, give the same events in the same order.
    @Test func theSampleEventsForSessionsAreInTheOrderOfTheTool() throws {
        let next = window(id: 9, pid: 200, bundleID: "com.apple.SecurityAgent", layer: 1000)
        let steps: [([WindowInfo], ScreenSession)] = [
            ([], .inFront), ([alert], .inFront), ([alert, password], .inFront), ([password], .behind), ([], .behind),
            ([next], .behind), ([next], .inFront), ([], .inFront), ([], .loginWindow), ([], .inFront),
        ]
        var events: [String] = []
        for (windows, session) in steps {
            run.show(windows, session: session)
            events += try run.look().map { "\($0["event"]!) \($0["reason"] ?? "")" }
        }
        let sample = try lines("0026/sample-events-sessions.jsonl").map {
            try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
        #expect(sample.map { "\($0["event"]!) \($0["reason"] ?? "")" }.filter { $0 != "updated " } == events)
    }

    /// For the lines of a run in a VM: PROMPTWATCH_EVENTS is a file with them.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROMPTWATCH_EVENTS"] != nil))
    func realEventsFitTheFormat() throws {
        let path = try #require(ProcessInfo.processInfo.environment["PROMPTWATCH_EVENTS"])
        var reader = EventReader(), count = 0
        for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") {
            try reader.read(String(line))
            count += 1
        }
        #expect(count > 0)
    }

    /// The reader must be able to complain, or the tests above prove nothing.
    @Test(arguments: [
        #"{"v":2,"event":"ready","time":"2026-12-28T21:00:00.000Z"}"#,
        #"{"v":1,"event":"ready","time":"2026-12-28T21:00:00Z"}"#,
        #"{"v":1,"event":"cleared","time":"2026-12-28T21:00:00.000Z","id":"p-1"}"#,
        #"{"v":1,"event":"blind","time":"2026-12-28T21:00:00.000Z"}"#,
        #"{"v":1,"event":"appeared","time":"2026-12-28T21:00:00.000Z","id":"p 1","firstSeen":"2026-12-28T21:00:00.000Z","kind":"camera","confidence":"certain","state":"visible","window":{"number":1,"ownerPid":1}}"#,
        #"{"v":1,"event":"appeared","time":"2026-12-28T21:00:00.000Z","id":"p-1","firstSeen":"2026-12-28T21:00:00.000Z","kind":"camera","confidence":"certain","state":"visible","window":{"number":1,"ownerPid":1},"title":"x"}"#,
    ])
    func theFormatTestFindsMistakes(_ line: String) {
        var reader = EventReader()
        #expect(throws: (any Error).self) { try reader.read(line) }
    }
}

extension PromptWatch {
    fileprivate func copy<Result>(_ use: (inout PromptWatch) throws -> Result) rethrows -> Result {
        var copy = self
        return try use(&copy)
    }
}
