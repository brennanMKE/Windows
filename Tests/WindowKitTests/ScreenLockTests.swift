import Foundation
import Testing
@testable import WindowKit

@Suite struct ScreenLockTests {
    private let shield = rawWindow(owner: "loginwindow", title: "Display 1 Shield")

    @Test func sessionFlagMeansLocked() {
        #expect(ScreenLock.isLocked(session: ["CGSSessionScreenIsLocked": true], windows: []))
    }

    @Test func loginwindowShieldMeansLocked() {
        #expect(ScreenLock.isLocked(session: nil, windows: [rawWindow(), shield]))
        #expect(ScreenLock.isLocked(session: ["CGSSessionScreenIsLocked": false], windows: [shield]))
    }

    @Test func ordinaryWindowsMeanUnlocked() {
        #expect(!ScreenLock.isLocked(session: [:], windows: [rawWindow(), rawWindow(title: nil)]))
    }

    @Test func noInformationMeansUnlocked() {
        #expect(!ScreenLock.isLocked(session: nil, windows: nil))
    }
}
