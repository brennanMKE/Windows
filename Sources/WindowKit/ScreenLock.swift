import CoreGraphics
import Foundation

// --- the locked screen ---
//
// This is the one failure mode that lies about itself. When the display sleeps,
// loginwindow raises a full-screen shield and EVERY application window leaves
// the on-screen list. A capture request then fails with "no matching window",
// which reads as "that app is not running" -- when in fact the app is fine and
// the screen is merely covered.
//
// Measured on joe 2026-10-04 with displaysleep=20: the on-screen list collapsed
// to com.apple.loginwindow plus a window titled "Display 1 Shield", and the Dock
// had vanished from it entirely.

public enum ScreenLock {
    /// Decides from a session dictionary and the raw on-screen window list.
    /// The list is only asked for when the session does not already say locked.
    public static func isLocked(session: [String: Any]?,
                                windows: @autoclosure () -> [RawWindow]?) -> Bool {
        if let locked = session?["CGSSessionScreenIsLocked"] as? Bool, locked {
            return true
        }
        // Belt and braces, and the signal actually observed: CGSSessionScreenIsLocked
        // is documented nowhere and its behaviour has shifted between releases, but
        // the shield window is right there in the list either way.
        return windows()?.contains(where: isShield) ?? false
    }

    /// The title alone is not enough: any app can have a window whose title ends
    /// in "Shield", such as a browser tab.
    static func isShield(_ window: RawWindow) -> Bool {
        window[kCGWindowOwnerName as String] as? String == "loginwindow"
            && ((window[kCGWindowName as String] as? String) ?? "").hasSuffix("Shield")
    }

    // MARK: - Live

    public static func isLockedNow() -> Bool {
        // Desktop elements are NOT excluded here -- the shield may well be one.
        isLocked(session: CGSessionCopyCurrentDictionary() as? [String: Any],
                 windows: WindowList.rawWindows(excludingDesktopElements: false))
    }
}
