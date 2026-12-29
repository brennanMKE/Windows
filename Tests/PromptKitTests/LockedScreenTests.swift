import Foundation
import PromptSamples
import Testing
import WindowKit
@testable import PromptKit

/// What becomes of a known prompt when the screen locks. In the VM its window stays. The
/// lists that lose it are made up, after Macs where a lock hid all windows.
@Suite struct LockedScreenTests {
    private final class Screen: @unchecked Sendable {
        var view: ScreenView? = ScreenView(windows: [])
    }

    private static let desktop = window(id: 7, pid: 70, bundleID: "com.apple.finder", appName: "Finder", layer: 0)
    private static let lock = window(id: 8, pid: 80, bundleID: "com.apple.loginwindow", appName: "loginwindow", layer: 2004)
    private static let prompt = window(id: 1, bundleID: "com.apple.SecurityAgent", layer: 1000)

    private let clock = Clock(PromptLogTests.start)
    private let screen = Screen()
    private let processes = ProcessTable([RunningProcess(pid: 100, parent: 1, start: 1, path: nil)])

    private func detector() -> PromptDetector {
        let screen = screen, clock = clock
        return PromptDetector(screen: { screen.view }, log: RecordedLog(), processes: processes, severalUsers: { _ in false },
                              now: { clock.date }, uptime: { clock.tick() })
    }

    private func show(_ windows: [WindowInfo], locked: Bool = false, asleep: Bool = false) {
        screen.view = ScreenView(windows: windows + [locked ? Self.lock : Self.desktop], isLocked: locked, isDisplayAsleep: asleep)
    }

    /// Behind the lock, with the desktop in the list as on macOS 26.
    private func showLocked(_ windows: [WindowInfo], asleep: Bool = false) {
        show(windows + [Self.desktop], locked: true, asleep: asleep)
    }

    @Test func aPromptInTheListIsNotHidden() throws {
        show([Self.prompt])
        var detector = detector()
        #expect(try detector.look().map(\.isHidden) == [false])
        #expect(!detector.isLocked)
        #expect(detector.isComplete)
        showLocked([Self.prompt])
        #expect(try detector.look().map(\.isHidden) == [false])
        #expect(detector.isLocked)
        #expect(!detector.isComplete)
    }

    @Test func aPromptThatVanishesWithTheLockIsUnknownUntilTheUnlock() throws {
        show([Self.prompt])
        var detector = detector()
        let before = try detector.look()
        showLocked([])
        for _ in 0..<100 { #expect(try detector.look().map(\.isHidden) == [true]) }
        show([Self.prompt])
        #expect(try detector.look() == before)
        #expect(detector.isComplete)
    }

    @Test func aHiddenPromptThatIsNotThereAfterTheUnlockIsGone() throws {
        show([Self.prompt])
        var detector = detector()
        _ = try detector.look()
        showLocked([])
        _ = try detector.look()
        show([])
        // Its window can come back a moment later.
        #expect(try detector.look().map(\.isHidden) == [true])
        #expect(!detector.isComplete)
        clock.advance(PromptDetector.settling)
        #expect(try detector.look() == [])
        #expect(detector.isComplete)
    }

    @Test func aPromptThatVanishesLongAfterTheLockIsGone() throws {
        showLocked([Self.prompt])
        var detector = detector()
        _ = try detector.look()
        clock.advance(PromptDetector.settling)
        _ = try detector.look()
        showLocked([])
        #expect(try detector.look() == [])
    }

    @Test func aPromptThatVanishesWithTheDisplayIsUnknown() throws {
        showLocked([Self.prompt])
        var detector = detector()
        _ = try detector.look()
        clock.advance(60)
        _ = try detector.look()
        showLocked([], asleep: true)
        #expect(try detector.look().map(\.isHidden) == [true])
        clock.advance(60)
        #expect(try detector.look().map(\.isHidden) == [true])
    }

    /// Seen on other Macs: a list with nothing but the lock.
    @Test func aListOfOnlyTheLockProvesNothing() throws {
        showLocked([Self.prompt])
        var detector = detector()
        _ = try detector.look()
        clock.advance(60)
        _ = try detector.look()
        show([], locked: true)
        #expect(try detector.look().map(\.isHidden) == [true])
    }

    @Test(arguments: [nil, RunningProcess(pid: 100, parent: 1, start: 2, path: nil)])
    func aPromptWhoseProgramHasEndedIsGone(_ other: RunningProcess?) throws {
        show([Self.prompt])
        var detector = detector()
        _ = try detector.look()
        showLocked([])
        processes.processes[100] = other
        #expect(try detector.look() == [])
    }

    @Test func withoutALockAPromptThatVanishesIsGone() throws {
        show([Self.prompt])
        var detector = detector()
        _ = try detector.look()
        show([], asleep: true)
        #expect(try detector.look() == [])
    }

    /// Recorded: five prompts before the lock, behind it, and with the display off.
    @Test func theRecordedPromptsStayBehindTheLock() throws {
        let sample = try #require(PromptSample.all.first { $0.name.hasSuffix("locked/raised-before") })
        var detector = detector()
        for (file, locked) in [("windows-unlocked.json", false), ("windows.json", true), ("windows-later.json", true)] {
            let view = ScreenView(windows: try sample.windows(file), isLocked: locked)
            screen.view = view
            #expect(!view.showsOnlyTheLock)
            #expect(try detector.look().map(\.isHidden) == Array(repeating: false, count: 5))
        }
        screen.view = ScreenView(windows: try sample.windows("windows-after.json"), isLocked: true)
        #expect(try detector.look() == [])
    }
}
