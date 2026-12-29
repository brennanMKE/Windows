import Foundation
import Security

/// What a request came back with.
public struct Answer: Equatable, Sendable {
    public enum Result: String, Codable, Sendable {
        case granted
        case denied
        /// It came back without a decision, so macOS may not have asked.
        case undecided
        /// It failed for a reason other than a refusal.
        case failed
    }

    public var result: Result
    public var detail: String?

    public init(_ result: Result, _ detail: String? = nil) {
        self.result = result
        self.detail = detail
    }

    /// From an errno, where 0 is success. macOS reports a refused folder as
    /// EPERM. EACCES is an ordinary file permission, which no prompt decides.
    public init(errno code: Int32) {
        switch code {
        case 0: self.init(.granted)
        case EPERM: self.init(.denied, "EPERM")
        default: self.init(.failed, String(cString: strerror(code)))
        }
    }

    /// From `AEDeterminePermissionToAutomateTarget`.
    public init(automationStatus status: OSStatus) {
        switch status {
        case 0: self.init(.granted)
        case -1743: self.init(.denied, "errAEEventNotPermitted")
        case -1744: self.init(.undecided, "errAEEventWouldRequireUserConsent")
        case -600: self.init(.failed, "procNotFound: the target is not running")
        default: self.init(.failed, "OSStatus \(status)")
        }
    }

    /// From `SecItemCopyMatching`, when it reads another program's item.
    public init(keychainStatus status: OSStatus) {
        switch status {
        case errSecSuccess: self.init(.granted)
        case errSecUserCanceled: self.init(.denied, "errSecUserCanceled")
        case errSecAuthFailed: self.init(.denied, "errSecAuthFailed")
        case errSecInteractionNotAllowed: self.init(.undecided, "errSecInteractionNotAllowed")
        case errSecItemNotFound: self.init(.failed, "errSecItemNotFound")
        default: self.init(.failed, "OSStatus \(status)")
        }
    }

    /// From `AuthorizationCopyRights`.
    public init(authorizationStatus status: OSStatus) {
        switch status {
        case errAuthorizationSuccess: self.init(.granted)
        case errAuthorizationCanceled: self.init(.denied, "errAuthorizationCanceled")
        case errAuthorizationDenied: self.init(.denied, "errAuthorizationDenied")
        case errAuthorizationInteractionNotAllowed:
            self.init(.undecided, "errAuthorizationInteractionNotAllowed")
        default: self.init(.failed, "OSStatus \(status)")
        }
    }
}

/// One line of PromptLab's log, as JSON. `asking` is written just before the
/// request and `answered` when it returns, so a log that ends with `asking`
/// means that the request is still waiting.
///
/// PromptLab cannot see whether macOS drew a prompt. An answer that came at
/// once is a hint that it did not, which is why `seconds` is there.
public struct LabEvent: Codable, Equatable, Sendable {
    public enum Name: String, Codable, Sendable {
        case refused, asking, answered
    }

    public var event: Name
    public var time: Date
    public var pid: Int32
    public var kind: String?
    /// What macOS says about the permission without asking, where it can.
    public var statusBefore: String?
    public var statusAfter: String?
    public var answer: Answer.Result?
    public var detail: String?
    public var seconds: Double?

    public init(
        _ event: Name, kind: PromptKind?, time: Date, pid: Int32,
        statusBefore: String? = nil, statusAfter: String? = nil,
        answer: Answer? = nil, detail: String? = nil, seconds: Double? = nil
    ) {
        self.event = event
        self.kind = kind?.rawValue
        self.time = time
        self.pid = pid
        self.statusBefore = statusBefore
        self.statusAfter = statusAfter
        self.answer = answer?.result
        self.detail = answer?.detail ?? detail
        self.seconds = seconds.map { ($0 * 1000).rounded() / 1000 }
    }

    public func line() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}
