import Foundation

/// Why a request cannot be carried out. `description` is the protocol's `error`.
public enum ShotRequestError: Error, Equatable, CustomStringConvertible {
    case notJSON
    case unknownOp(String)
    case missingTarget
    case invalidWindowID
    case invalidTitle

    public var description: String {
        switch self {
        case .notJSON: "request is not valid JSON"
        case .unknownOp(let op): "unknown op '\(op)'; expected list or capture"
        case .missingTarget: "capture needs windowID or bundleID"
        case .invalidWindowID: "windowID is not valid; expected a whole number from 0 to \(UInt32.max)"
        case .invalidTitle: "title is not valid; expected a string"
        }
    }
}

/// A decoded shotd request file.
///
/// Decoding is in steps because the agent answers in steps: bad JSON is refused
/// before the screen is woken, a bad op or target only afterwards.
public struct ShotRequest {
    public enum Operation: Equatable, Sendable {
        case list
        case capture
    }

    /// The request as received, for logging.
    public let fields: [String: Any]

    public init(data: Data) throws(ShotRequestError) {
        guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw .notJSON
        }
        self.fields = fields
    }

    /// The requested operation. A request without one is a capture.
    public func operation() throws(ShotRequestError) -> Operation {
        let op = (fields["op"] as? String) ?? "capture"
        switch op {
        case "list": return .list
        case "capture": return .capture
        default: throw .unknownOp(op)
        }
    }

    /// What to capture. An explicit windowID wins; otherwise bundleID, then
    /// an optional title substring to disambiguate. A windowID that is present
    /// but not valid is an error, even with a bundleID: the caller asked for one
    /// exact window, so capturing another would be wrong. For the same reason a
    /// title that is present but not a string is an error, not a missing title.
    public func target() throws(ShotRequestError) -> CaptureTarget {
        if let value = fields["windowID"] {
            guard let wid = Self.windowID(value) else { throw .invalidWindowID }
            return .window(wid)
        }
        if let bundle = fields["bundleID"] as? String {
            guard let value = fields["title"] else { return .app(bundleID: bundle, title: nil) }
            guard let title = value as? String else { throw .invalidTitle }
            return .app(bundleID: bundle, title: title)
        }
        throw .missingTarget
    }

    private static func windowID(_ value: Any) -> UInt32? {
        // JSON true and false are NSNumbers too, and would cast to 1 and 0.
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return (number as? Int).flatMap(UInt32.init(exactly:))
    }
}

/// The window a capture request asks for.
public enum CaptureTarget: Equatable, Sendable {
    case window(UInt32)
    case app(bundleID: String, title: String?)

    /// The windows that match, in the order given. The first is the one to
    /// capture, so pass them largest first. A title that matches nothing gives
    /// no windows: another window of the app is not what the caller asked for.
    public func matches(in windows: [WindowInfo]) -> [WindowInfo] {
        switch self {
        case .window(let id):
            return windows.filter { $0.windowID == id }
        case .app(let bundleID, let title):
            let candidates = windows.filter { $0.bundleID == bundleID }
            guard let title, !title.isEmpty else { return candidates }
            return candidates.filter { $0.title.localizedCaseInsensitiveContains(title) }
        }
    }

    /// The windows to report when nothing matched. If the app has windows, the
    /// title was wrong and only they help. Otherwise it is nearly always a
    /// bundle ID typo or an app that is not running, and the full list is the
    /// answer to both.
    public func suggestions(in windows: [WindowInfo]) -> [WindowInfo] {
        guard case .app(let bundleID, _) = self else { return windows }
        let sameApp = windows.filter { $0.bundleID == bundleID }
        return sameApp.isEmpty ? windows : sameApp
    }
}
