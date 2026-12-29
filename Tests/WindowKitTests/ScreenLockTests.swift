import Foundation
import PromptSamples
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

    /// The shield of macOS 26, and the windows that are there before it.
    @Test(arguments: [("Window Server", "Display 1 Shield", 2147483646), ("loginwindow", nil, 2004), ("loginwindow", "", 2001)])
    func macOS26LockMeansLocked(_ owner: String, _ title: String?, _ layer: Int) {
        #expect(ScreenLock.isLocked(session: nil, windows: [rawWindow(), rawWindow(owner: owner, title: title, layer: layer)]))
    }

    /// Recorded in a VM: a list from while the screen was locked says so by itself, also
    /// before there is a shield, and one from before the lock does not.
    @Test(arguments: PromptSample.all)
    func theListAloneSaysWhetherASampleIsLocked(_ sample: PromptSample) throws {
        for file in try sample.windowFiles {
            let raw = try sample.windows(file).map {
                rawWindow(owner: $0.appName, title: $0.title, layer: $0.layer)
            }
            let locked = sample.facts.screen == "locked" && file != "windows-unlocked.json"
            #expect(ScreenLock.isLocked(session: nil, windows: raw) == locked, "\(file)")
        }
    }

    @Test func ordinaryWindowsMeanUnlocked() {
        #expect(!ScreenLock.isLocked(session: [:], windows: [rawWindow(), rawWindow(title: nil)]))
    }

    @Test(arguments: ["Example Browser", "Loginwindow Helper", nil])
    func anotherAppsShieldTitleMeansUnlocked(_ owner: String?) {
        #expect(!ScreenLock.isLocked(session: [:], windows: [rawWindow(owner: owner, title: "NVIDIA Shield")]))
    }

    /// The window server's own windows are always there, and an app can use its name.
    @Test(arguments: [("Display 1 Backstop", -2147483626), ("Menubar", 24), ("NVIDIA Shield", 0)])
    func otherWindowServerWindowsMeanUnlocked(_ title: String, _ layer: Int) {
        #expect(!ScreenLock.isLocked(session: [:], windows: [rawWindow(owner: "Window Server", title: title, layer: layer)]))
    }

    /// Its log-out dialog has the layer 1000.
    @Test func otherLoginwindowWindowsMeanUnlocked() {
        #expect(!ScreenLock.isLocked(session: [:], windows: [rawWindow(owner: "loginwindow", title: "Login"),
                                                             rawWindow(owner: "loginwindow", title: "", layer: 1000),
                                                             rawWindow(owner: "loginwindow", title: nil)]))
    }

    @Test func noInformationMeansUnlocked() {
        #expect(!ScreenLock.isLocked(session: nil, windows: nil))
    }
}
