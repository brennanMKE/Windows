import CoreGraphics
import Foundation

/// The windows on the screen at one moment, and whether the screen was locked then.
/// A list from behind a lock can lack windows that are still open.
public struct ScreenView: Equatable, Sendable {
    public var windows: [WindowInfo]
    public var isLocked: Bool
    public var isDisplayAsleep: Bool

    public init(windows: [WindowInfo], isLocked: Bool = false, isDisplayAsleep: Bool = false) {
        self.windows = windows
        self.isLocked = isLocked
        self.isDisplayAsleep = isDisplayAsleep
    }

    /// Whether the list shows the lock and nothing behind it. macOS 26 lists other
    /// programs' windows too, at least the desktop.
    public var showsOnlyTheLock: Bool {
        isLocked && windows.allSatisfy { ["loginwindow", "Window Server"].contains($0.appName) }
    }

    /// Nil if the window server gave no list.
    public static func current() -> ScreenView? {
        // Asked before and after the list, so that a list from the moment of locking or
        // unlocking counts as one of a locked screen.
        let before = sessionIsLocked()
        guard let raw = WindowList.rawWindows(excludingDesktopElements: false) else { return nil }
        return ScreenView(
            windows: WindowList.parse(raw, options: .everything, appForPID: WindowList.runningApp),
            isLocked: before || ScreenLock.isLocked(session: session(), windows: raw),
            isDisplayAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0)
    }

    private static func session() -> [String: Any]? {
        CGSessionCopyCurrentDictionary() as? [String: Any]
    }

    private static func sessionIsLocked() -> Bool {
        ScreenLock.isLocked(session: session(), windows: nil)
    }
}
