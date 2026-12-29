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

    /// Whether a window is one that macOS puts up only while the screen is locked.
    ///
    /// Before macOS 26, loginwindow owned the shield. Since then the window server
    /// owns it, and it follows only when the display is turned off. What is there
    /// from the start of a lock are loginwindow's own windows, with the layers 2004
    /// and 2001. Its log-out dialog has the layer 1000.
    ///
    /// The title alone is not enough: any app can have a window whose title ends
    /// in "Shield", such as a browser tab.
    static func isShield(_ window: RawWindow) -> Bool {
        let layer = window[kCGWindowLayer as String] as? Int ?? 0
        let hasShieldTitle = ((window[kCGWindowName as String] as? String) ?? "").hasSuffix("Shield")
        switch window[kCGWindowOwnerName as String] as? String {
        case "loginwindow": return hasShieldTitle || layer > 2000
        // Above every level that an app is meant to use.
        case "Window Server": return hasShieldTitle && layer > CGWindowLevelForKey(.maximumWindow)
        default: return false
        }
    }

    // MARK: - Live

    public static func isLockedNow() -> Bool {
        // Desktop elements are NOT excluded here -- the shield may well be one.
        isLocked(session: CGSessionCopyCurrentDictionary() as? [String: Any],
                 windows: WindowList.rawWindows(excludingDesktopElements: false))
    }
}
