import Foundation

/// A request that waits for an answer, as the log tells it.
struct PromptRequest: Equatable, Sendable {
    /// Tells it from any other request, also in a later read.
    var key: String
    var owner: PromptOwner
    var kind: PromptKind
    var permission: String?
    /// The user of the session that it is in, as the log tells it. That is not always the
    /// account of the program: one that runs as root asks in the session it was started in.
    var user: uid_t?
    /// When macOS was about to show it. Its window comes up after that.
    var shown: Date
    /// The same by the clock that nobody can set back, if known.
    var shownUptime: TimeInterval?
    /// The process that waits for the answer. Without it nothing waits any more. Nil if
    /// the prompt outlasts it, as for Accessibility.
    var keeper: LoggedProcess?
    /// The program of macOS that started the app, if `accessing` was taken from its line.
    var launcher: LoggedProcess?
    var accessing: LoggedProcess?
    var requesting: LoggedProcess?
    var responsible: LoggedProcess?
    /// False if lines that belong to it are missing, perhaps because they are older.
    var isComplete = true
}

/// What a read of the log says about prompts. Making it can take long if the log is
/// busy, so make it where nothing waits.
public struct LogFindings: Sendable {
    let requests: [PromptRequest]

    public init(_ entries: [LogEntry]) {
        requests = PromptLog.openRequests(in: entries)
    }
}

/// Finds the open requests in log entries. docs/prompt-kinds.md shows the lines.
///
/// A line that has another form than expected is passed over. That leaves a request
/// with less detail or none, and never a wrong one.
struct PromptLog {
    /// Those that are on the screen or about to be, by the time they were shown.
    static func openRequests(in entries: [LogEntry]) -> [PromptRequest] {
        var log = PromptLog()
        for entry in entries { log.read(entry) }
        return log.open()
    }

    /// Swift parses a pattern anew each time that its code runs. In the code for a line,
    /// that took fourteen times as long as all the rest. So they are made once for each read.
    private struct Patterns {
        let attribution = /AUTHREQ_ATTRIBUTION: msgID=([\d.]+), attribution=/
        let prompting = /AUTHREQ_PROMPTING: msgID=([\d.]+), service=(\w+), subject=/
        let context = /AUTHREQ_CTX: msgID=([\d.]+), function=.*?, service=(\w+), preflight=no,/
        let result = /AUTHREQ_RESULT: msgID=([\d.]+),/
        let indirectRequest = /REQUEST: .*sender_pid=(\d+),.* function=TCCAccessRequestIndirect, msgID=([\d.]+)/
        let indirectReply = /REPLY: .*function=TCCAccessRequestIndirect, msgID=([\d.]+)/
        let process = /identifier=(.*?), pid=(\d+), auid=(\d+), euid=\d+, (?:responsible_path=.*?, )?binary_path=(.*?)\}(?:,|$)/
        let keychainPrompt = /displaying keychain prompt for (.*?)\((\d+)\)(?:;|$)/
        let keychainSession = /Retrieved UID (\d+) for this session/
        let keychainAnswer = /user (?:approved|did not approve) 'allow' for .*?\((\d+)\)(?:[:,]|$)/
        let evaluation = /Process (.*) \(PID (\d+)\) evaluates .*\(engine (\d+),/
        let right = /\n\s+"?([\w.-]+)"?,?/
        let mechanism = /engine (\d+): running mechanism (\S+)/
        let sessionOwner = /Validating session owner .* \((\d+)\) for .*\(engine (\d+)\)$/
        let engineEnd = /\(engine (\d+)\)$/
        let localNetwork = /Local network preference not yet set, prompting for (.*) \(([\w.-]+)\)/
        let launch = /LAUNCH: Successful launched \S+ pid=(\d+) (\S+) \(quarantined\)/
        let gatekeeperType = /present prompt: (?:uid=(\d+), )?.*type=(\w+), op\.ident=([\w-]+),/
        let gatekeeperShown = /Prompt shown .*, \(id: (.*?)\), \(bundle_id: (\(null\)|.*?)\)/
        let gatekeeperAnswer = /handle prompt response=.*, op\.ident=([\w-]+),/
        let gatekeeperEnd = /Terminating process due to Gatekeeper rejection: (\d+),/
    }

    private let patterns = Patterns()

    private struct Attribution {
        var accessing, requesting, responsible: LoggedProcess?
        /// Of the one that asks. The responsible one can be in another session.
        var user: uid_t?
    }

    private struct Launch {
        var date: Date
        var process, launcher: LoggedProcess
    }

    /// Open requests in the order in which they came up.
    private var requests: [PromptRequest] = []
    /// Privacy requests that wait behind another one, by key.
    private var queued: Set<String> = []
    /// Whose privacy prompt is on the screen, for each tccd.
    private var current: [Int32: String] = [:]
    private var attributions: [String: Attribution] = [:]
    /// The last attribution of any request, by the process that asked. One that it asked for itself comes first.
    private var askers: [Int32: Attribution] = [:]
    /// The privacy request that a thread of tccd works on.
    private var threads: [String: String] = [:]
    /// The check that a thread of tccd works on, with its service. Most need no prompt.
    private var checks: [String: (key: String, service: String)] = [:]
    private var senders: [String: Int32] = [:]
    private var chains: [String: Attribution] = [:]
    /// Rights and client by authd's engine.
    private var engines: [String: (client: LoggedProcess, right: String?)] = [:]
    /// The user of the session, by authd's engine.
    private var sessionOwners: [String: uid_t] = [:]
    /// The keychain request that a thread of securityd works on.
    private var keychainThreads: [UInt64: String] = [:]
    private var gatekeeperTypes: [String: (type: String, id: String, user: uid_t?)] = [:]
    private var launches: [Launch] = []

    private mutating func read(_ entry: LogEntry) {
        switch entry.process {
        case "tccd": readTCC(entry)
        case "securityd": readKeychain(entry)
        case "authd": readAuthorization(entry)
        case "nehelper": readLocalNetwork(entry)
        case "syspolicyd", "CoreServicesUIAgent": readGatekeeper(entry)
        default: break
        }
        // Whoever logs this is the one that asks, whatever program it is.
        if entry.message.hasSuffix(" activating connection: mach=true listener=false peer=false name=com.apple.universalaccessAuthWarn") {
            readAccessibility(entry)
        }
    }

    private mutating func open() -> [PromptRequest] {
        for index in requests.indices where requests[index].owner == .coreServicesUIAgent {
            addLaunch(to: &requests[index])
        }
        return requests.filter { !queued.contains($0.key) }.sorted {
            guard let first = $0.shownUptime, let second = $1.shownUptime else { return $0.shown < $1.shown }
            return first < second
        }
    }

    private mutating func add(_ request: PromptRequest) {
        end(request.key)
        requests.append(request)
    }

    private mutating func end(_ key: String) {
        requests.removeAll { $0.key == key }
    }

    /// For requests that the log gives no ID. The same program can ask again later.
    private static func key(_ name: String, _ date: Date) -> String {
        "\(name)-\(Int64((date.timeIntervalSince1970 * 1000).rounded()))"
    }

    private func isRepeated(_ name: String, _ date: Date) -> Bool {
        requests.contains { $0.key.hasPrefix(name + "-") && date.timeIntervalSince($0.shown) < 1 }
    }

    private static func keeper(_ entry: LogEntry) -> LoggedProcess {
        LoggedProcess(pid: entry.pid, path: entry.path)
    }

    // MARK: - Privacy

    private mutating func readTCC(_ entry: LogEntry) {
        let message = entry.message
        let thread = "\(entry.pid):\(entry.thread)"
        func key(_ id: Substring) -> String { "tcc-\(entry.pid)-\(id)" }

        if let match = message.prefixMatch(of: patterns.attribution) {
            guard let attribution = attribution(message) else { return }
            attributions[key(match.1)] = attribution
            if let pid = (attribution.accessing ?? attribution.requesting)?.pid {
                // WindowServer can check the same program a moment later. Its own check counts.
                func isOwn(_ attribution: Attribution?) -> Bool { attribution?.requesting?.pid == pid }
                if isOwn(attribution) || !isOwn(askers[pid]) { askers[pid] = attribution }
            }
        } else if let match = message.prefixMatch(of: patterns.context) {
            checks[thread] = (key(match.1), String(match.2))
        } else if let match = message.prefixMatch(of: patterns.prompting) {
            let key = key(match.1), service = String(match.2)
            let attribution = attributions[key] ?? requests.first { $0.key == key }.map {
                Attribution(accessing: $0.accessing, requesting: $0.requesting, responsible: $0.responsible, user: $0.user)
            }
            add(PromptRequest(
                key: key, owner: .userNotificationCenter, kind: Self.kind(service: service), permission: service,
                user: attribution?.user, shown: entry.date, shownUptime: entry.uptime, keeper: Self.keeper(entry),
                // tccd names no accessing process if the requesting one asks for itself.
                accessing: attribution?.accessing ?? attribution?.requesting,
                requesting: attribution?.requesting,
                responsible: process(after: "Resp:", in: message) ?? attribution?.responsible,
                isComplete: attribution?.requesting != nil))
            threads[thread] = key
            // One at a time. The next is logged at once, and again when its turn comes.
            if current[entry.pid] == nil || current[entry.pid] == key {
                current[entry.pid] = key
                queued.remove(key)
            } else {
                queued.insert(key)
            }
        } else if message.hasPrefix("Delaying prompt for") {
            guard let key = threads[thread] else { return }
            queued.insert(key)
            if current[entry.pid] == key { current[entry.pid] = nil }
        } else if let match = message.prefixMatch(of: patterns.result) {
            let key = key(match.1)
            if checks[thread]?.key == key { checks[thread] = nil }
            attributions[key] = nil
            end(key)
            queued.remove(key)
            if current[entry.pid] == key { current[entry.pid] = nil }
        } else if let match = message.prefixMatch(
            of: patterns.indirectRequest) {
            threads[thread] = key(match.2)
            senders[thread] = Int32(match.1)
            chains[thread] = nil
        } else if let match = message.prefixMatch(of: patterns.indirectReply) {
            end(key(match.1))
        } else if message.hasPrefix("AttributionChain:") {
            // The thread looks at the app to be controlled too. That one is the sender.
            guard let chain = attribution(message), let accessing = chain.accessing,
                  accessing.pid != senders[thread], chain.requesting?.pid == senders[thread] else { return }
            chains[thread] = chain
        } else if message.hasPrefix("Prompting for access to indirect object ") {
            let chain = chains[thread]
            // Both names are free text, so " by " can be in one of them.
            let names = message.components(separatedBy: " by ")
            let responsible = chain?.responsible
                ?? (names.count == 2 ? LoggedProcess(name: names[1]) : nil)
            add(PromptRequest(
                key: threads[thread] ?? "tcc-\(thread)", owner: .userNotificationCenter, kind: .automation,
                permission: "kTCCServiceAppleEvents", user: chain?.user, shown: entry.date, shownUptime: entry.uptime, keeper: Self.keeper(entry),
                accessing: chain?.accessing, requesting: chain?.requesting, responsible: responsible,
                isComplete: chain != nil))
        }
    }

    private static func kind(service: String) -> PromptKind {
        switch service {
        case "kTCCServiceSystemPolicyDesktopFolder", "kTCCServiceSystemPolicyDocumentsFolder",
             "kTCCServiceSystemPolicyDownloadsFolder": .folder
        case "kTCCServiceSystemPolicyRemovableVolumes": .removableVolumes
        case "kTCCServiceAddressBook": .contacts
        case "kTCCServiceCalendar": .calendar
        case "kTCCServiceCamera": .camera
        case "kTCCServiceMicrophone": .microphone
        case "kTCCServiceAppleEvents": .automation
        case "kTCCServiceAccessibility": .accessibility
        case "kTCCServiceScreenCapture": .screenRecording
        case "kTCCServiceListenEvent": .inputMonitoring
        default: .privacy
        }
    }

    /// Nil unless each role is there at most once. A path can hold any text, also one
    /// that looks like another role.
    private func attribution(_ message: String) -> Attribution? {
        var result = Attribution()
        for (role, path) in [("accessing=", \Attribution.accessing), ("requesting=", \.requesting),
                             ("responsible=", \.responsible)] {
            let count = message.components(separatedBy: role + "{TCCDProcess: ").count - 1
            guard count <= 1 else { return nil }
            result[keyPath: path] = process(after: role, in: message)
        }
        result.user = user(after: "accessing=", in: message) ?? user(after: "requesting=", in: message)
        // tccd leaves the role out if the asking process is responsible for itself. The
        // samples bear that out: AUTHREQ_PROMPTING then always names that process.
        if !message.contains("responsible={") { result.responsible = result.accessing ?? result.requesting }
        return result
    }

    private func process(after role: String, in message: String) -> LoggedProcess? {
        guard let match = match(after: role, in: message) else { return nil }
        return LoggedProcess(pid: Int32(match.2), identifier: String(match.1), path: String(match.4))
    }

    /// The user who logged in to the session of that process. It stays the same if the
    /// process runs as root.
    private func user(after role: String, in message: String) -> uid_t? {
        match(after: role, in: message).flatMap { uid_t($0.3) }
    }

    private func match(after role: String, in message: String) -> (Substring, Substring, Substring, Substring, Substring)? {
        guard let start = message.range(of: role + "{TCCDProcess: ") else { return nil }
        return message[start.upperBound...].prefixMatch(of: patterns.process)?.output
    }

    // MARK: - Accessibility, Screen Recording and Input Monitoring

    private mutating func readAccessibility(_ entry: LogEntry) {
        // For the last two, tccd asks for the prompt by itself, in the middle of its check.
        guard entry.process != "tccd" else { return readPromptOfCheck(entry) }
        // It logs two such lines for one prompt, and may end at once. The prompt stays.
        guard !isRepeated("accessibility-\(entry.pid)", entry.date) else { return }
        // Its check for the permission comes just before, and tells who is responsible.
        let check = askers[entry.pid]
        add(PromptRequest(
            key: Self.key("accessibility-\(entry.pid)", entry.date), owner: .accessibilityWarning, kind: .accessibility,
            permission: "kTCCServiceAccessibility", user: check?.user, shown: entry.date, shownUptime: entry.uptime, keeper: nil,
            accessing: check?.accessing ?? check?.requesting ?? LoggedProcess(pid: entry.pid, path: entry.path),
            requesting: check?.requesting, responsible: check?.responsible, isComplete: check != nil))
    }

    private mutating func readPromptOfCheck(_ entry: LogEntry) {
        // Without the line that tells the service, only that there is a prompt is known.
        let check = checks["\(entry.pid):\(entry.thread)"]
        // The check ends at once, with a result of its own, and the prompt stays.
        let key = check.map { "warning-" + $0.key } ?? Self.key("warning-\(entry.pid)", entry.date)
        let attribution = check.flatMap { attributions[$0.key] }
        add(PromptRequest(
            key: key, owner: .accessibilityWarning, kind: check.map { Self.kind(service: $0.service) } ?? .privacy,
            permission: check?.service, user: attribution?.user, shown: entry.date, shownUptime: entry.uptime, keeper: nil,
            accessing: attribution?.accessing ?? attribution?.requesting, requesting: attribution?.requesting,
            responsible: attribution?.responsible, isComplete: attribution?.requesting != nil))
    }

    // MARK: - Passwords

    private mutating func readKeychain(_ entry: LogEntry) {
        // The longer form of the line goes on with the item's name, which stays here.
        if let match = entry.message.prefixMatch(of: patterns.keychainPrompt) {
            // There are two such lines for one prompt.
            guard !isRepeated("keychain-\(match.2)", entry.date) else { return }
            let key = Self.key("keychain-\(match.2)", entry.date)
            keychainThreads[entry.thread] = key
            add(PromptRequest(
                key: key, owner: .securityAgent, kind: .keychain,
                shown: entry.date, shownUptime: entry.uptime, keeper: Self.keeper(entry),
                accessing: LoggedProcess(pid: Int32(match.2), path: String(match.1))))
        } else if let match = entry.message.wholeMatch(of: patterns.keychainSession) {
            // It comes just after the other line, and also for prompts of other kinds.
            guard let key = keychainThreads.removeValue(forKey: entry.thread),
                  let index = requests.firstIndex(where: { $0.key == key }) else { return }
            requests[index].user = uid_t(match.1)
        } else if let match = entry.message.firstMatch(of: patterns.keychainAnswer) {
            requests.removeAll { $0.key.hasPrefix("keychain-\(match.1)-") }
        }
    }

    private mutating func readAuthorization(_ entry: LogEntry) {
        let message = entry.message
        func key(_ engine: Substring) -> String { "password-\(entry.pid)-\(engine)" }

        if let match = message.prefixMatch(of: patterns.evaluation) {
            // The rights are on lines of their own. Two or more have no short name.
            let rights = message.matches(of: patterns.right).map { String($0.1) }
            engines[key(match.3)] = (LoggedProcess(pid: Int32(match.2), path: String(match.1)), rights.count == 1 ? rights[0] : nil)
        } else if let match = message.prefixMatch(of: patterns.mechanism) {
            let key = key(match.1)
            // The step after it, `builtin:authenticate,privileged`, checks the password.
            guard match.2 == "builtin:authenticate" else { return end(key) }
            add(PromptRequest(
                key: key, owner: .securityAgent, kind: .password, permission: engines[key]?.right,
                user: sessionOwners[key], shown: entry.date, shownUptime: entry.uptime, keeper: Self.keeper(entry), accessing: engines[key]?.client,
                isComplete: engines[key] != nil))
        } else if let match = message.firstMatch(of: patterns.engineEnd) {
            if let owner = message.prefixMatch(of: patterns.sessionOwner) { sessionOwners[key(owner.2)] = uid_t(owner.1) }
            end(key(match.1))
        }
    }

    // MARK: - Local Network

    private mutating func readLocalNetwork(_ entry: LogEntry) {
        if let match = entry.message.wholeMatch(of: patterns.localNetwork) {
            add(PromptRequest(
                key: Self.key("network-\(match.2)", entry.date), owner: .userNotificationCenter, kind: .localNetwork,
                shown: entry.date, shownUptime: entry.uptime, keeper: Self.keeper(entry),
                responsible: LoggedProcess(name: String(match.1), identifier: String(match.2))))
        } else if entry.message.hasPrefix("User responded with local network") {
            // It does not say whose. With several, none can be named any more.
            let open = requests.filter { $0.kind == .localNetwork && $0.keeper?.pid == entry.pid }
            open.forEach { end($0.key) }
            for var request in open.dropFirst() {
                request.responsible = nil
                request.isComplete = false
                requests.append(request)
            }
        }
    }

    // MARK: - Gatekeeper

    private mutating func readGatekeeper(_ entry: LogEntry) {
        let message = entry.message
        let thread = "\(entry.pid):\(entry.thread)"
        if entry.process == "CoreServicesUIAgent" {
            if let match = message.prefixMatch(of: patterns.launch) {
                launches.append(Launch(date: entry.date, process: LoggedProcess(pid: Int32(match.1), identifier: String(match.2)),
                                       launcher: Self.keeper(entry)))
            }
        } else if let match = message.prefixMatch(of: patterns.gatekeeperType) {
            gatekeeperTypes[thread] = (String(match.2), String(match.3), match.1.flatMap { uid_t($0) })
        } else if let match = message.prefixMatch(of: patterns.gatekeeperShown) {
            let type = gatekeeperTypes.removeValue(forKey: thread)
            // From the second start on, one or both can be missing.
            let identifier = [match.2, match.1].first { $0 != "(null)" }.map(String.init)
            add(PromptRequest(
                key: "gatekeeper-\(type?.id ?? thread)", owner: .coreServicesUIAgent, kind: .gatekeeper,
                permission: type?.type, user: type?.user, shown: entry.date, shownUptime: entry.uptime, keeper: Self.keeper(entry),
                accessing: identifier.map { LoggedProcess(identifier: $0) }, isComplete: type != nil))
        } else if let match = message.prefixMatch(of: patterns.gatekeeperAnswer) {
            end("gatekeeper-\(match.1)")
        } else if let match = message.prefixMatch(of: patterns.gatekeeperEnd) {
            launches.removeAll { $0.process.pid == Int32(match.1) }
        }
    }

    /// The app that was started and is now held. Only that line has its PID.
    private func addLaunch(to request: inout PromptRequest) {
        let identifier = request.accessing?.identifier
        // The launch can be logged just after the prompt.
        let fitting = launches.filter {
            $0.date < request.shown + 1 && (identifier == nil || $0.process.identifier == identifier)
        }
        if fitting.count == 1 { (request.accessing, request.launcher) = (fitting[0].process, fitting[0].launcher) }
    }
}
