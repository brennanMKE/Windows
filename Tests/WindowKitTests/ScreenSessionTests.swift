import Testing
@testable import WindowKit

/// The values are those that macOS 26.6.2 gave in a VM, for each kind of process.
@Suite struct ScreenSessionTests {
    private func session(onConsole: Bool, loginDone: Bool) -> [String: Any] {
        ["kCGSSessionOnConsoleKey": onConsole, "kCGSessionLoginDoneKey": loginDone, "kCGSSessionUserIDKey": 501]
    }

    /// A program or an SSH login of a user who is logged in on the screen.
    @Test func aUsersOwnSession() {
        #expect(ScreenSession.of(session: session(onConsole: true, loginDone: true), consoleUser: "admin") == .inFront)
        // The session decides, also while the console's user already is another one.
        #expect(ScreenSession.of(session: session(onConsole: true, loginDone: true), consoleUser: "loginwindow") == .inFront)
    }

    @Test func aSessionBehind() {
        for user in ["loginwindow", "other"] {
            #expect(ScreenSession.of(session: session(onConsole: false, loginDone: true), consoleUser: user) == .behind)
        }
    }

    /// An agent of launchd for the login window.
    @Test func theLoginWindowsOwnSession() {
        #expect(ScreenSession.of(session: session(onConsole: true, loginDone: false), consoleUser: "loginwindow") == .loginWindow)
    }

    @Test(arguments: [("admin", .inFront), ("loginwindow", .loginWindow), ("", .loginWindow), (nil, .loginWindow)] as [(String?, ScreenSession)])
    func aDaemonGoesByTheConsolesUser(_ user: String?, _ expected: ScreenSession) {
        #expect(ScreenSession.of(session: nil, consoleUser: user) == expected)
    }

    /// If a version of macOS leaves the keys out, all stays as it was.
    @Test func missingKeysMeanInFront() {
        #expect(ScreenSession.of(session: [:], consoleUser: nil) == .inFront)
    }
}
