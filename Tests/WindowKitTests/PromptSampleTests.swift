import Foundation
import PromptSamples
import Testing
@testable import WindowKit

@Suite struct PromptSampleTests {
    static let prompts = [
        "accessibility", "accessibility-by-tool", "admin-password", "admin-password-by-tool",
        "apple-events", "apple-events-by-tool", "calendar", "calendar-by-tool", "camera", "camera-by-tool",
        "contacts", "contacts-by-tool", "desktop", "desktop-by-ls", "desktop-by-tool", "documents", "gatekeeper-blocked", "gatekeeper-damaged",
        "gatekeeper-first-open", "input-monitoring", "input-monitoring-by-tool", "keychain", "keychain-by-tool", "local-network", "microphone",
        "screen-recording", "screen-recording-by-tool",
    ]
    static let controls = [
        "administrator-answered-silently", "app-alert", "desktop", "gatekeeper-verifying",
        "notification-banner", "privacy-answered-silently", "security-agent-without-window", "system-alert",
    ]
    /// The programs that draw prompts.
    static let owners: Set = [
        "com.apple.UserNotificationCenter", "com.apple.SecurityAgent",
        "com.apple.coreservices.uiagent", "com.apple.accessibility.universalAccessAuthWarn",
    ]

    @Test func everySampleIsThere() {
        let names = Set(PromptSample.all.map { $0.name.split(separator: "/").dropFirst().joined(separator: "/") })
        let unlocked = Self.prompts + ["gatekeeper-blocked-again", "screen-recording-reminder", "two-at-once", "two-on-the-screen"]
        // The plain desktop is also a prompt's name: the Desktop folder's.
        #expect(names == Set(unlocked.map { "unlocked/\($0)" } + Self.controls.map { "unlocked/control-\($0)" }
            + Self.prompts.map { "locked/\($0)" } + ["locked/raised-before", "locked/control-desktop"]))
    }

    /// Other tools match the text of `windows --json`, so a sample must have it to
    /// the letter.
    @Test(arguments: PromptSample.all)
    func windowsAreWhatTheToolPrints(_ sample: PromptSample) throws {
        #expect(try sample.windowFiles.contains("windows.json"))
        #expect(try sample.windowFiles.contains("windows-after.json"))
        for file in try sample.windowFiles {
            let windows = try sample.windows(file)
            #expect(windows.contains { $0.appName == "Window Server" }, "\(file)")
            #expect(try WindowReport.json(windows) + "\n" == sample.text(file), "\(file)")
        }
    }

    @Test(arguments: PromptSample.all.filter { !$0.facts.prompts.isEmpty })
    func aPromptHasAWindowThatGoesAway(_ sample: PromptSample) throws {
        func owned(_ file: String) throws -> Int {
            try sample.windows(file).count { Self.owners.contains($0.bundleID) }
        }
        #expect(try owned("windows.json") == sample.facts.prompts.count)
        #expect(try owned("windows-after.json") == sample.facts.promptsAfter.count)
    }

    /// The cases that a rule about the owner alone gets wrong.
    @Test func twoControlsHaveAWindowOfAPromptsOwner() throws {
        func window(_ name: String, _ owner: String) throws -> WindowInfo? {
            let sample = try #require(PromptSample.all.first { $0.name.hasSuffix("unlocked/control-\(name)") })
            return try sample.windows().first { $0.bundleID == owner }
        }
        let alert = try #require(try window("system-alert", "com.apple.UserNotificationCenter"))
        #expect(alert.layer == 8)
        #expect(alert.title == "")
        let progress = try #require(try window("gatekeeper-verifying", "com.apple.coreservices.uiagent"))
        #expect(progress.layer == 3)
        #expect(progress.width == 400)
        #expect(progress.height == 70)
    }

    @Test(arguments: PromptSample.all)
    func theLogHasOnlyWholeLines(_ sample: PromptSample) throws {
        let entry = /^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} +\w+ +\S+\[\d+:\w+\] .+/
        // authd puts each right on a line of its own.
        let continuation = #/^ {4}"?[\w.-]+"?,?$|^\)$/#
        for file in ["raised.log", "ended.log"] {
            for line in try sample.text(file).split(separator: "\n") {
                #expect(line.contains(entry) || line.contains(continuation), "\(file): \(line)")
            }
        }
    }

    /// Every prompt but those for Accessibility has a line that names its cause,
    /// also behind a locked screen.
    @Test(arguments: PromptSample.all.filter { !$0.facts.prompts.isEmpty })
    func theLogSaysThatAPromptIsUp(_ sample: PromptSample) throws {
        let log = try sample.text("raised.log")
        for prompt in sample.facts.prompts {
            let line: Regex<Substring>? = switch prompt.kind {
            case "folder": /AUTHREQ_PROMPTING: .*service=kTCCServiceSystemPolicy/
            case "contacts": /AUTHREQ_PROMPTING: .*service=kTCCServiceAddressBook/
            case "calendar": /AUTHREQ_PROMPTING: .*service=kTCCServiceCalendar/
            case "camera": /AUTHREQ_PROMPTING: .*service=kTCCServiceCamera/
            case "microphone": /AUTHREQ_PROMPTING: .*service=kTCCServiceMicrophone/
            case "automation": /Prompting for access to indirect object Finder by (?:PromptLab|LabHost)/
            case "keychain": /displaying keychain prompt for .*(?:PromptLab\.app|lab-tool)/
            case "password": #/running mechanism builtin:authenticate /#
            case "local-network": /prompting for PromptLab \(co\.sstools\.PromptLab\)/
            case "screen-recording": /AUTHREQ_CTX: .*service=kTCCServiceScreenCapture, preflight=no/
            case "input-monitoring": /AUTHREQ_CTX: .*service=kTCCServiceListenEvent, preflight=no/
            case "gatekeeper": /present prompt: .*type=\w+/
            default: nil
            }
            if let line {
                #expect(log.contains(line), "\(prompt.kind)")
            } else {
                #expect(["accessibility", "screen-recording-reminder"].contains(prompt.kind))
            }
        }
    }

    /// The lock leaves prompts in the list, and adds loginwindow's windows. The shield
    /// comes later, with the display's sleep.
    @Test func aLockCoversPromptsButKeepsThem() throws {
        let sample = try #require(PromptSample.all.first { $0.name.hasSuffix("locked/raised-before") })
        func prompts(_ file: String) throws -> [UInt32] {
            try sample.windows(file).filter { Self.owners.contains($0.bundleID) }.map(\.windowID).sorted()
        }
        let before = try prompts("windows-unlocked.json")
        #expect(before.count == 5)
        #expect(try prompts("windows.json") == before)
        #expect(try prompts("windows-later.json") == before)
        #expect(try !sample.windows("windows-unlocked.json").contains { $0.appName == "loginwindow" })
        #expect(try sample.windows().contains { $0.appName == "loginwindow" && $0.layer == 2004 })
        #expect(try !sample.windows().contains { $0.title == "Display 1 Shield" })
        #expect(try sample.windows("windows-later.json").contains {
            $0.appName == "Window Server" && $0.title == "Display 1 Shield"
        })
    }

    // MARK: - Personal data

    /// Samples are public. The recording script cleans them, and this is the check
    /// on it.
    @Test(arguments: PromptSample.all)
    func nothingPersonalIsInASample(_ sample: PromptSample) throws {
        for file in try FileManager.default.contentsOfDirectory(atPath: sample.folder.path) {
            #expect(try Self.personal(in: sample.text(file)) == [], "\(file)")
        }
        for file in try sample.windowFiles {
            for window in try sample.windows(file) {
                #expect(window.bundleID.hasPrefix("com.apple.") || window.bundleID.hasPrefix("co.sstools.")
                    || ["Window Server", "osascript"].contains(window.appName), "\(window)")
                #expect(window.bundleID != "com.apple.Safari")
            }
        }
    }

    @Test(arguments: [
        "path=/Users/someone/file", #""title" : "\/Users\/someone""#, "/home/someone", "/var/folders/ab/c_1/T/x",
        "from 192.168.64.2", "fe80::1c2:3", "2001:db8:1:2:3:4:5:6", "3c:22:fb:00:11:22", "someone@example.com",
        "https://example.com", "Someones-Mac.local", "credential someone (501)", "owner someone (501)",
    ])
    func personalDataIsFound(_ text: String) {
        #expect(!Self.personal(in: text).isEmpty)
    }

    static func personal(in text: String) -> [String] {
        let patterns: [Regex<Substring>] = [
            /\\?\/(?:Users|home)\\?\/[^\s"]*/,
            /\/var\/folders\/[^\s"]*/,
            /\b\d{1,3}(?:\.\d{1,3}){3}\b/,
            /\b(?:[0-9a-fA-F]{1,4}:){3,7}[0-9a-fA-F]{1,4}\b/,
            /\b[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*::[0-9a-fA-F]+/,
            /[\w.+-]+@[\w-]+\.\w+/,
            /https?:\/\/[^\s"]*/,
            /[\w-]+\.local\b/,
            /\b(?:credential|owner|user) (?!USER)\w+ \(\d+\)/,
        ]
        return patterns.flatMap { text.matches(of: $0).map { String($0.output) } }
    }
}
