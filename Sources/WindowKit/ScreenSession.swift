import CoreGraphics
import Foundation
import SystemConfiguration

/// Whose windows a list has, compared with what is on the screen. Each login session has
/// windows of its own, and the login window is a session too. docs/prompt-kinds.md has
/// the evidence.
public enum ScreenSession: Sendable {
    /// Those on the screen.
    case inFront
    /// Those of a session that is still logged in, while the screen shows another one or
    /// the login window.
    case behind
    /// Those of the login window. `SecurityAgent` draws it, as it draws password prompts.
    case loginWindow

    /// Decides from this process's session dictionary. A process without one, such as a
    /// daemon, gets the windows of the session that was in front when it first asked, and
    /// no list while that is not in front. So for it the console's user counts.
    static func of(session: [String: Any]?, consoleUser: @autoclosure () -> String?) -> ScreenSession {
        guard let session else {
            return [nil, "", "loginwindow"].contains(consoleUser()) ? .loginWindow : .inFront
        }
        if session[kCGSessionLoginDoneKey as String] as? Bool == false { return .loginWindow }
        return session[kCGSessionOnConsoleKey as String] as? Bool == false ? .behind : .inFront
    }

    // MARK: - Live

    static func current() -> ScreenSession {
        of(session: CGSessionCopyCurrentDictionary() as? [String: Any],
           consoleUser: SCDynamicStoreCopyConsoleUser(nil, nil, nil) as String?)
    }
}
