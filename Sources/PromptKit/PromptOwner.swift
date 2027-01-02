import WindowKit

/// The programs of macOS that draw prompts. docs/prompt-kinds.md has the evidence.
enum PromptOwner: String, CaseIterable, Sendable {
    /// Privacy prompts, and also any alert that a program without a window asks for.
    /// Their windows are alike.
    case userNotificationCenter = "com.apple.UserNotificationCenter"
    /// Keychain items and administrator passwords.
    case securityAgent = "com.apple.SecurityAgent"
    /// Gatekeeper.
    case coreServicesUIAgent = "com.apple.coreservices.uiagent"
    /// Accessibility, Screen Recording and Input Monitoring. Only the titles of their windows
    /// differ, and a title needs Screen Recording.
    case accessibilityWarning = "com.apple.accessibility.universalAccessAuthWarn"

    /// The owner's name in the window list, for when its bundle ID is not known.
    var appName: String {
        switch self {
        case .userNotificationCenter: "UserNotificationCenter"
        case .securityAgent: "SecurityAgent"
        case .coreServicesUIAgent: "CoreServicesUIAgent"
        case .accessibilityWarning: "universalAccessAuthWarn"
        }
    }

    /// Nil for a window that is not a prompt. Size and title do not count: behind a
    /// locked screen a prompt can be 4 × 4 points, and a title needs Screen Recording.
    init?(of window: WindowInfo) {
        let owner = Self.allCases.first {
            $0.rawValue == window.bundleID || window.bundleID == "<none>" && $0.appName == window.appName
        }
        guard let owner else { return nil }
        // "Verifying…", which Gatekeeper shows while it checks a large app.
        if owner == .coreServicesUIAgent && window.layer == 3 { return nil }
        self = owner
    }

    /// All that the window alone can say.
    var kind: PromptKind {
        switch self {
        case .userNotificationCenter, .accessibilityWarning: .privacy
        case .securityAgent: .keychainOrPassword
        case .coreServicesUIAgent: .gatekeeper
        }
    }

    var confidence: Confidence {
        switch self {
        case .userNotificationCenter, .coreServicesUIAgent: .possible
        case .securityAgent, .accessibilityWarning: .certain
        }
    }
}

extension Prompt {
    /// The prompts in a list of the windows on screen, in the order in which they came
    /// up. The list alone gives the kind only as far as the owner tells it.
    public static func prompts(in windows: [WindowInfo]) -> [Prompt] {
        windows
            .compactMap { window in
                PromptOwner(of: window).map {
                    Prompt(windowID: window.windowID, ownerPID: window.pid, kind: $0.kind, confidence: $0.confidence)
                }
            }
            .sorted { $0.windowID < $1.windowID }
    }
}
