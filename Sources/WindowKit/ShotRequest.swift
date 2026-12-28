import Foundation

/// Why a request cannot be carried out. `description` is the protocol's `error`.
public enum ShotRequestError: Error, Equatable, CustomStringConvertible {
    case notJSON
    case unknownOp(String)
    case missingTarget

    public var description: String {
        switch self {
        case .notJSON: "request is not valid JSON"
        case .unknownOp(let op): "unknown op '\(op)'; expected list or capture"
        case .missingTarget: "capture needs windowID or bundleID"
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
    /// an optional title substring to disambiguate.
    public func target() throws(ShotRequestError) -> CaptureTarget {
        if let wid = fields["windowID"] as? UInt32
            ?? (fields["windowID"] as? Int).map(UInt32.init) {
            return .window(wid)
        }
        if let bundle = fields["bundleID"] as? String {
            return .app(bundleID: bundle, title: fields["title"] as? String)
        }
        throw .missingTarget
    }
}

/// The window a capture request asks for.
public enum CaptureTarget: Equatable, Sendable {
    case window(UInt32)
    case app(bundleID: String, title: String?)

    /// The windows that match, in the order given. The first is the one to
    /// capture, so pass them largest first.
    public func matches(in windows: [WindowInfo]) -> [WindowInfo] {
        switch self {
        case .window(let id):
            return windows.filter { $0.windowID == id }
        case .app(let bundleID, let title):
            let candidates = windows.filter { $0.bundleID == bundleID }
            guard let title, !title.isEmpty else { return candidates }
            let narrowed = candidates.filter { $0.title.localizedCaseInsensitiveContains(title) }
            return narrowed.isEmpty ? candidates : narrowed
        }
    }
}
