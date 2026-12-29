import CoreGraphics
import Foundation

/// The windows of this process's session at one moment, whether the screen was locked
/// then, and whether that session was the one on it. A list from behind a lock can lack
/// windows that are still open.
public struct ScreenView: Equatable, Sendable {
    public var windows: [WindowInfo]
    public var isLocked: Bool
    public var isDisplayAsleep: Bool
    public var session: ScreenSession

    public init(windows: [WindowInfo], isLocked: Bool = false, isDisplayAsleep: Bool = false,
                session: ScreenSession = .inFront) {
        self.windows = windows
        self.isLocked = isLocked
        self.isDisplayAsleep = isDisplayAsleep
        self.session = session
    }

    /// Whether the list shows the lock and nothing behind it. macOS 26 lists other
    /// programs' windows too, at least the desktop.
    public var showsOnlyTheLock: Bool {
        isLocked && windows.allSatisfy { ["loginwindow", "Window Server"].contains($0.appName) }
    }

    /// Nil if the window server gave no list.
    public static func current() -> ScreenView? {
        // Asked before and after the list, so that a list from the moment of locking or
        // unlocking counts as one of a locked screen. The same for a switch of the user.
        let before = sessionIsLocked(), sessionBefore = ScreenSession.current()
        guard let raw = WindowList.rawWindows(excludingDesktopElements: false) else { return nil }
        let sessionAfter = ScreenSession.current()
        return ScreenView(
            windows: WindowList.parse(raw, options: .everything, appForPID: WindowList.runningApp),
            isLocked: before || ScreenLock.isLocked(session: session(), windows: raw),
            isDisplayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0,
            session: sessionAfter == .inFront ? sessionBefore : sessionAfter)
    }

    private static func session() -> [String: Any]? {
        CGSessionCopyCurrentDictionary() as? [String: Any]
    }

    private static func sessionIsLocked() -> Bool {
        ScreenLock.isLocked(session: session(), windows: nil)
    }
}
