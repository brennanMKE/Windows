import PromptSamples
import Testing
import WindowKit
@testable import PromptKit

/// What the window list alone tells.
@Suite struct PromptWindowTests {
    /// What the samples call a prompt, and what its window says about it.
    static let kinds: [String: (kind: PromptKind, confidence: Confidence)] = [
        "accessibility": (.accessibility, .certain),
        "admin-password": (.keychainOrPassword, .certain), "keychain": (.keychainOrPassword, .certain),
        "gatekeeper": (.gatekeeper, .possible),
        "folder-access": (.privacy, .possible), "contacts": (.privacy, .possible), "calendar": (.privacy, .possible),
        "camera": (.privacy, .possible), "microphone": (.privacy, .possible), "automation": (.privacy, .possible),
        "local-network": (.privacy, .possible), "screen-recording-reminder": (.privacy, .possible),
    ]

    private func check(_ found: [Prompt], _ expected: [PromptSample.Prompt], _ file: String) throws {
        let expected = try expected.map { try #require(Self.kinds[$0.kind]) }
        #expect(found.map(\.kind.rawValue).sorted() == expected.map(\.kind.rawValue).sorted(), "\(file)")
        #expect(found.count { $0.confidence == .certain } == expected.count { $0.confidence == .certain }, "\(file)")
    }

    @Test(arguments: PromptSample.all.filter { !$0.name.hasSuffix("control-system-alert") })
    func everyPromptIsRecognizedAndNoControlIs(_ sample: PromptSample) throws {
        for file in try sample.windowFiles {
            let up = file == "windows-after.json" ? sample.facts.promptsAfter : sample.facts.prompts
            try check(Prompt.prompts(in: sample.windows(file)), up, file)
        }
    }

    /// Without Screen Recording there are no titles, and nothing may depend on them.
    @Test(arguments: PromptSample.all)
    func titlesChangeNothing(_ sample: PromptSample) throws {
        let windows = try sample.windows()
        let untitled = windows.map { window in
            var window = window
            window.title = ""
            return window
        }
        #expect(Prompt.prompts(in: untitled) == Prompt.prompts(in: windows))
    }

    /// Its window is that of a privacy prompt, so it can only be reported as possible.
    @Test func anOrdinaryAlertIsNeverCertain() throws {
        let sample = try #require(PromptSample.all.first { $0.name.hasSuffix("control-system-alert") })
        let found = try Prompt.prompts(in: sample.windows())
        #expect(found.map(\.confidence) == [.possible])
        #expect(found.map(\.kind) == [.privacy])
        #expect(try Prompt.prompts(in: sample.windows("windows-after.json")) == [])
    }

    @Test func anOwnerWithoutABundleIDIsRecognizedByName() {
        #expect(Prompt.prompts(in: [window(bundleID: "<none>", appName: "SecurityAgent")]).count == 1)
        #expect(Prompt.prompts(in: [window(bundleID: "com.example.app", appName: "SecurityAgent")]) == [])
    }

    @Test func gatekeepersProgressIsNoPrompt() {
        let owner = "com.apple.coreservices.uiagent"
        #expect(Prompt.prompts(in: [window(bundleID: owner, layer: 3)]) == [])
        #expect(Prompt.prompts(in: [window(id: 5, bundleID: owner, layer: 3), window(id: 6, bundleID: owner, layer: 8)])
            .map(\.windowID) == [6])
    }

    /// Other tools rely on these words.
    @Test func kindsHaveTheAgreedNames() {
        #expect(PromptKind.allCases.map(\.rawValue) == [
            "folder", "removable-volumes", "contacts", "calendar", "camera", "microphone", "automation",
            "accessibility", "local-network", "gatekeeper", "keychain", "password", "keychain-or-password", "privacy",
        ])
    }
}

func window(id: UInt32 = 1, pid: Int32 = 100, bundleID: String = "com.apple.UserNotificationCenter",
            appName: String = "Example", layer: Int = 8) -> WindowInfo {
    WindowInfo(windowID: id, pid: pid, bundleID: bundleID, appName: appName, title: "",
               width: 4, height: 4, onScreen: true, layer: layer)
}
