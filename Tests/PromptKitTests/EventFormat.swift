import Foundation

/// Reads lines as docs/promptwatch-events.md tells readers to, and complains about every
/// line that does not fit it. It shares no code with what writes them.
struct EventReader {
    struct Problem: Error, CustomStringConvertible {
        var description: String
    }

    typealias Object = [String: Any]

    /// The open prompts, with all that is known about each.
    private(set) var open: [String: Object] = [:]
    private(set) var isReady = false
    private(set) var isComplete = false
    private(set) var isBlind = false
    /// IDs that are gone. None may come back.
    private var gone: Set<String> = []
    /// The unbroken run of `appeared` lines until now. Before `ready`, that is the listing.
    private var listed: Set<String> = []

    static let kinds: Set = ["folder", "removable-volumes", "contacts", "calendar", "camera", "microphone", "automation",
                             "accessibility", "screen-recording", "input-monitoring", "local-network", "gatekeeper", "keychain", "password",
                             "keychain-or-password", "privacy"]

    static let reasons: Set = ["screen-locked", "cannot-list-windows", "session-not-in-front", "login-window"]

    mutating func read(_ line: String) throws {
        func require(_ condition: Bool, _ what: String) throws {
            guard condition else { throw Problem(description: "\(what): \(line)") }
        }
        try require(line.utf8.count < 65536 && !line.contains("\n"), "one line under 64 KiB")
        guard let event = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object else {
            throw Problem(description: "no object: \(line)")
        }
        try require(event["v"] as? Int == 1, "version")
        try require(Self.isTime(event["time"]), "time")
        guard let name = event["event"] as? String else { throw Problem(description: "no event: \(line)") }
        let id = event["id"] as? String
        if let reason = event["reason"] { try require(Self.reasons.contains(reason as? String ?? ""), "reason") }
        func requireKeys(_ required: Set<String>, optional: Set<String> = []) throws {
            let keys = Set(event.keys)
            try require(required.isSubset(of: keys), "missing \(required.subtracting(keys))")
            let extra = keys.subtracting(required).subtracting(optional)
            try require(extra.isEmpty, "not in the format: \(extra)")
        }
        let details: Set = ["permission", "accessing", "requesting", "responsible", "reason"]

        switch name {
        case "appeared":
            try requireKeys(["v", "event", "time", "id", "firstSeen", "kind", "confidence", "state", "window"], optional: details)
            try require(Self.isTime(event["firstSeen"]), "firstSeen")
            try require(Self.isWindow(event["window"]), "window")
            try checkDetails(event, line)
            try require(id!.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) != nil, "id")
            try require(!gone.contains(id!), "an ID is used again")
            listed.insert(id!)
            open[id!] = event
        case "updated":
            try requireKeys(["v", "event", "time", "id"], optional: details.union(["kind", "confidence", "state"]))
            try require(event.count > 4, "nothing has changed")
            try checkDetails(event, line)
            try require(isReady && id.map { open[$0] != nil } == true, "not open")
            for (key, value) in event where !["event", "time", "v"].contains(key) { open[id!]![key] = value }
            if event["state"] as? String == "visible" { open[id!]!["reason"] = nil }
            listed = []
        case "cleared":
            try requireKeys(["v", "event", "time", "id"])
            try require(isReady && id.map { open.removeValue(forKey: $0) != nil } == true, "not open")
            gone.insert(id!)
            listed = []
        case "ready":
            try requireKeys(["v", "event", "time"], optional: ["complete", "reason"])
            (isReady, isBlind) = (true, false)
            isComplete = event["complete"] as? Bool ?? true
            try require(isComplete == (event["reason"] == nil), "reason goes with incomplete")
            if isComplete {
                gone.formUnion(Set(open.keys).subtracting(listed))
                open = open.filter { listed.contains($0.key) }
            }
            listed = []
        case "blind":
            try requireKeys(["v", "event", "time", "reason"])
            (isBlind, isReady, listed) = (true, false, [])
        default:
            break // Readers must ignore what they do not know.
        }
    }

    private func checkDetails(_ event: Object, _ line: String) throws {
        func require(_ condition: Bool, _ what: String) throws {
            guard condition else { throw Problem(description: "\(what): \(line)") }
        }
        if let kind = event["kind"] { try require(Self.kinds.contains(kind as? String ?? ""), "kind") }
        if let value = event["confidence"] { try require(["certain", "possible"].contains(value as? String), "confidence") }
        if let state = event["state"] {
            try require(["visible", "unknown"].contains(state as? String), "state")
            try require((state as? String == "unknown") == (event["reason"] != nil), "reason goes with unknown")
        } else {
            try require(event["reason"] == nil, "reason without state")
        }
        if let permission = event["permission"] { try require((permission as? String)?.isEmpty == false, "permission") }
        for role in ["accessing", "requesting", "responsible"] {
            guard let value = event[role] else { continue }
            guard let process = value as? Object, !process.isEmpty else { throw Problem(description: "\(role): \(line)") }
            let parents: Set = role == "accessing" ? ["parents", "parentsComplete"] : []
            try require(Set(process.keys).isSubset(of: parents.union(["pid", "start", "name", "path", "identifier"])), "keys of \(role)")
            if let pid = process["pid"] { try require(pid as? Int32 != nil, "pid") }
            if let start = process["start"] { try require(Self.isMicroseconds(start), "start") }
            if let name = process["name"] { try require((1...128).contains((name as? String)?.utf8.count ?? 0), "name") }
            if let list = process["parents"] {
                guard let list = list as? [Object] else { throw Problem(description: "parents: \(line)") }
                try require(list.count <= 64, "too many parents")
                try require(list.allSatisfy { Set($0.keys) == ["pid", "start"] && Self.isMicroseconds($0["start"]) && $0["pid"] as? Int != 1 }, "parents")
            }
            if let complete = process["parentsComplete"] { try require(complete as? Bool == false, "parentsComplete is only ever false") }
        }
    }

    private static func isTime(_ value: Any?) -> Bool {
        (value as? String)?.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z/) != nil
    }

    private static func isMicroseconds(_ value: Any?) -> Bool {
        (value as? Int64).map { $0 > 0 } ?? false
    }

    private static func isWindow(_ value: Any?) -> Bool {
        guard let window = value as? Object, Set(window.keys).isSubset(of: ["number", "ownerPid", "ownerStart"]) else { return false }
        return window["number"] as? UInt32 != nil && window["ownerPid"] as? Int32 != nil
            && (window["ownerStart"] == nil || isMicroseconds(window["ownerStart"]))
    }
}
