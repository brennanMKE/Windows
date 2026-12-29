import CryptoKit
import Foundation

/// One line that `promptwatch` writes. docs/promptwatch-events.md is the reference for
/// the format. A field that is nil is left out, which means that it is unknown.
public struct PromptEvent: Equatable, Sendable, Encodable {
    public enum Name: String, Encodable, Sendable {
        case appeared, updated, cleared, ready, blind
    }

    public enum State: String, Encodable, Sendable {
        case visible, unknown
    }

    public enum Reason: String, Encodable, Sendable {
        case screenLocked = "screen-locked"
        case cannotListWindows = "cannot-list-windows"
        /// The screen shows another user's session, or the login window.
        case sessionNotInFront = "session-not-in-front"
        /// This looks at the login window, and not at a user's session.
        case loginWindow = "login-window"
    }

    public struct Window: Equatable, Sendable, Encodable {
        public var number: UInt32
        public var ownerPid: Int32
        public var ownerStart: Int64?
    }

    public var v = 1
    public var event: Name
    public var time: Time
    public var id: String?
    public var firstSeen: Time?
    public var kind: PromptKind?
    public var confidence: Confidence?
    public var permission: String?
    public var state: State?
    public var reason: Reason?
    public var window: Window?
    public var accessing, requesting, responsible: PromptProcess?
    /// Only in `ready`, and only if false.
    public var complete: Bool?

    /// A time as the format has it: in UTC, with milliseconds.
    public struct Time: Equatable, Sendable, Encodable {
        public var date: Date

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
    }

    init(_ event: Name, _ date: Date) {
        self.event = event
        time = Time(date: date)
    }

    /// The event as one line of JSON, with the line break. It stays under 64 KiB, because
    /// everything of variable length in it is limited.
    public func line() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }
}

/// Turns what the detector sees, look by look, into events.
public struct PromptWatch {
    private struct Known {
        var prompt: Prompt
        var firstSeen: Date
    }

    private let bootSession: String
    private var known: [String: Known] = [:]
    /// Whether every open prompt has to be listed again: at the start, after `blind`, and
    /// when an incomplete state ends.
    private var needsListing = true
    private var isBlind = false
    private var lastGap: PromptEvent.Reason?

    /// `bootSession` tells this start of the Mac from any other.
    public init(bootSession: String = PromptWatch.currentBootSession()) {
        self.bootSession = bootSession
    }

    /// The events since the last look. `prompts` is nil if the windows could not be listed.
    /// `gap` says why there can be more prompts than these, if so.
    public mutating func events(for prompts: [Prompt]?, gap: PromptEvent.Reason?, at date: Date) -> [PromptEvent] {
        guard let prompts else {
            defer { (isBlind, needsListing) = (true, true) }
            guard !isBlind else { return [] }
            var event = PromptEvent(.blind, date)
            event.reason = .cannotListWindows
            return [event]
        }
        if gap == nil && lastGap != nil { needsListing = true }
        // From now on this sees another part of what is on the screen, so say so at once. A
        // lock is no such change, because macOS 26 goes on to list all prompts.
        let losesTheScreen = !needsListing && gap != lastGap && (gap == .sessionNotInFront || gap == .loginWindow)
        if losesTheScreen { needsListing = true }
        // After `blind`, nobody saw the end of those that are missing.
        let sawTheLastLook = !isBlind
        isBlind = false
        lastGap = gap

        let before = known
        known = [:]
        var changes: [PromptEvent] = [], new: [PromptEvent] = []
        for prompt in prompts {
            let id = Self.id(of: prompt, bootSession: bootSession)
            let firstSeen = before[id]?.firstSeen ?? date
            known[id] = Known(prompt: prompt, firstSeen: firstSeen)
            if needsListing || before[id] == nil {
                new.append(Self.appeared(prompt, id: id, firstSeen: firstSeen, at: date))
            } else if let old = before[id]?.prompt, let event = Self.updated(old, prompt, id: id, at: date) {
                changes.append(event)
            }
        }
        // One that was unknown is not listed again if it is gone, and a complete listing says
        // that. One that was visible until now was seen to go.
        let cleared = before.filter { id, old in
            known[id] == nil && sawTheLastLook && !(needsListing && gap == nil && old.prompt.isHidden)
        }.sorted { $0.value.prompt.windowID < $1.value.prompt.windowID }
            .map { id, _ in
                var event = PromptEvent(.cleared, date)
                event.id = id
                return event
            }
        if needsListing {
            needsListing = false
            var ready = PromptEvent(.ready, date)
            if let gap { (ready.complete, ready.reason) = (false, gap) }
            var blind = PromptEvent(.blind, date)
            blind.reason = gap
            return cleared + (losesTheScreen ? [blind] : []) + new + [ready]
        }
        return cleared + changes + new
    }

    private static func appeared(_ prompt: Prompt, id: String, firstSeen: Date, at date: Date) -> PromptEvent {
        var event = PromptEvent(.appeared, date)
        event.id = id
        event.firstSeen = .init(date: firstSeen)
        event.kind = prompt.kind
        event.confidence = prompt.confidence
        event.permission = prompt.permission.map { plain($0, 256) }
        event.setState(of: prompt)
        event.window = .init(number: prompt.windowID, ownerPid: prompt.ownerPID, ownerStart: prompt.ownerStart)
        event.accessing = prompt.accessing.map(limited)
        event.requesting = prompt.requesting.map(limited)
        event.responsible = prompt.responsible.map(limited)
        return event
    }

    /// Only what has changed, or nil if nothing has.
    private static func updated(_ old: Prompt, _ new: Prompt, id: String, at date: Date) -> PromptEvent? {
        guard old != new else { return nil }
        let whole = appeared(new, id: id, firstSeen: date, at: date)
        var event = PromptEvent(.updated, date)
        if old.kind != new.kind { event.kind = whole.kind }
        if old.confidence != new.confidence { event.confidence = whole.confidence }
        if old.permission != new.permission { event.permission = whole.permission }
        if old.isHidden != new.isHidden { event.setState(of: new) }
        if old.accessing != new.accessing { event.accessing = whole.accessing }
        if old.requesting != new.requesting { event.requesting = whole.requesting }
        if old.responsible != new.responsible { event.responsible = whole.responsible }
        guard event != PromptEvent(.updated, date) else { return nil }
        event.id = id
        return event
    }

    // MARK: - The ID

    /// The same for the same prompt whenever and by whomever it is seen, and never the
    /// same for another one: a window's number is used once while its owner runs.
    static func id(of prompt: Prompt, bootSession: String) -> String {
        let source = "\(bootSession)/\(prompt.ownerPID)/\(prompt.ownerStart ?? 0)/\(prompt.windowID)"
        return "p-" + SHA256.hash(data: Data(source.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// macOS makes a new one at each start.
    public static func currentBootSession() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0 else { return "" }
        var value = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &value, &size, nil, 0) == 0 else { return "" }
        return String(decoding: value.prefix { $0 != 0 }, as: UTF8.self)
    }

    // MARK: - Text of other programs

    /// Names come from other programs, and readers may show them. At most `limit` bytes,
    /// and no character that breaks a line or turns its direction.
    static func plain(_ text: String, _ limit: Int) -> String {
        let turning: Set<UInt32> = [0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        var result = "", bytes = 0
        for character in text {
            let kept = String(String.UnicodeScalarView(character.unicodeScalars.filter {
                ![.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
                    && !turning.contains($0.value)
            }))
            bytes += kept.utf8.count
            guard bytes <= limit else { break }
            result += kept
        }
        return result
    }

    private static func limited(_ process: PromptProcess) -> PromptProcess {
        var process = process
        process.name = process.name.map { plain($0, 128) }
        process.identifier = process.identifier.map { plain($0, 256) }
        // A part of a path would name another file. This is twice what macOS allows.
        if let path = process.path, path.utf8.count > 2048 { process.path = nil }
        return process
    }
}

extension PromptEvent {
    fileprivate mutating func setState(of prompt: Prompt) {
        state = prompt.isHidden ? .unknown : .visible
        reason = prompt.isHidden ? .screenLocked : nil
    }
}
