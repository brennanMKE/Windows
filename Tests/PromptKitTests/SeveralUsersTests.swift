import Foundation
import Testing
import WindowKit
@testable import PromptKit

/// Two users are logged in. The log has the requests of both, and the window list the windows
/// of one. The lines have the form that macOS 26.6.2 gave in a VM with two users.
@Suite struct SeveralUsersTests {
    /// 501 is Ann, 502 is Ben. Each has a set of the programs of macOS that show prompts.
    private static let ann: uid_t = 501, ben: uid_t = 502
    private static let agents: [uid_t: [String: Int32]] = [
        ann: ["UserNotificationCenter": 110, "SecurityAgent": 111, "CoreServicesUIAgent": 112, "universalAccessAuthWarn": 113, "tccd": 114],
        ben: ["UserNotificationCenter": 120, "SecurityAgent": 121, "CoreServicesUIAgent": 122, "universalAccessAuthWarn": 123, "tccd": 124],
    ]

    private let clock = Clock(PromptLogTests.start)
    private let log = RecordedLog()
    private let processes: ProcessTable

    init() {
        processes = ProcessTable([
            RunningProcess(pid: 10, parent: 1, start: 1, path: "/Applications/A", user: Self.ann),
            RunningProcess(pid: 20, parent: 1, start: 1, path: "/Applications/B", user: Self.ben),
            RunningProcess(pid: 400, parent: 1, start: 1, path: nil, user: 0),
        ])
        for (user, agents) in Self.agents {
            for pid in agents.values { processes.processes[pid] = RunningProcess(pid: pid, parent: 1, start: 1, path: nil, user: user) }
        }
    }

    private func entry(_ process: String, _ message: String, pid: Int32 = 400, thread: UInt64 = 1) -> LogEntry {
        clock.advance(0.01)
        return LogEntry(date: clock.date, uptime: clock.uptime, process: process, pid: pid, thread: thread, message: message)
    }

    private func check(_ agent: String, of user: uid_t, count: UInt32 = 1, severalUsers: Bool = true,
                       logout: Date = .distantPast) throws -> [Prompt] {
        let bundleIDs = ["universalAccessAuthWarn": "com.apple.accessibility.universalAccessAuthWarn",
                         "CoreServicesUIAgent": "com.apple.coreservices.uiagent"]
        let bundleID = bundleIDs[agent] ?? "com.apple.\(agent)"
        let layer = agent == "SecurityAgent" ? 1000 : 8
        let windows = (1...count).map { window(id: $0, pid: Self.agents[user]![agent]!, bundleID: bundleID, layer: layer) }
        let clock = clock
        var detector = PromptDetector(
            screen: { ScreenView(windows: windows) }, log: log, processes: processes, severalUsers: { severalUsers || $0 <= logout },
            now: { clock.date }, uptime: { clock.tick() })
        let prompts = try detector.check()
        #expect(prompts.count == Int(count))
        return prompts
    }

    // MARK: - Lines

    private func password(_ path: String, _ pid: Int32, owner: uid_t?, engine: Int) -> [LogEntry] {
        [entry("authd", "Process \(path) (PID \(pid)) evaluates 1 rights with flags 00000003 (engine \(engine), token 4): (\n    \"system.privilege.admin\"\n)")]
            + (owner.map { [entry("authd", "Validating session owner name (\($0)) for system.privilege.admin (engine \(engine))")] } ?? [])
            + [entry("authd", "engine \(engine): running mechanism builtin:authenticate (1 of 3)")]
    }

    private func keychain(_ path: String, _ pid: Int32, owner: uid_t?, thread: UInt64) -> [LogEntry] {
        [entry("securityd", "displaying keychain prompt for \(path)(\(pid))", thread: thread),
         entry("securityd", "displaying keychain prompt for \(path)(\(pid)); ACL: item", thread: thread)]
            + (owner.map { [entry("securityd", "Retrieved UID \($0) for this session", thread: thread)] } ?? [])
    }

    private func tcc(_ name: String, _ pid: Int32, auid: uint, euid: uid_t, role: String) -> String {
        "\(role){TCCDProcess: identifier=\(name), pid=\(pid), auid=\(auid), euid=\(euid), binary_path=/Applications/\(name)}"
    }

    private func camera(_ name: String, _ pid: Int32, auid: uint, euid: uid_t? = nil, tccd: Int32) -> [LogEntry] {
        let id = "\(pid).1", process = tcc(name, pid, auid: auid, euid: euid ?? auid, role: "")
        return [entry("tccd", "AUTHREQ_ATTRIBUTION: msgID=\(id), attribution={requesting=\(process), },", pid: tccd),
                entry("tccd", "AUTHREQ_PROMPTING: msgID=\(id), service=kTCCServiceCamera, subject=Sub:{\(name)}Resp:\(process),", pid: tccd)]
    }

    private func gatekeeper(_ id: String, _ pid: Int32, of user: uid_t, launchedFor launcher: uid_t? = nil) -> [LogEntry] {
        [entry("CoreServicesUIAgent", "LAUNCH: Successful launched 0x0-0x51051 pid=\(pid) \(id) (quarantined)  '<private>'",
               pid: Self.agents[launcher ?? user]!["CoreServicesUIAgent"]!),
         entry("syspolicyd", "present prompt: uid=\(user), conn=yes, type=NotDeveloperID, op.ident=AB-\(pid), info.ident=CD-2, info={<private>}"),
         entry("syspolicyd", "Prompt shown (6, 0), waiting for response: PST: (path: ab), (team: (null)), (id: (null)), (bundle_id: (null))")]
    }

    // MARK: - Each kind

    @Test func eachSessionHasItsOwnPasswordPrompt() throws {
        log.recorded = password("/Applications/A", 10, owner: Self.ann, engine: 1) + password("/Applications/B", 20, owner: Self.ben, engine: 2)
        #expect(try check("SecurityAgent", of: Self.ann).map(\.accessing?.pid) == [10])
        #expect(try check("SecurityAgent", of: Self.ben).map(\.accessing?.pid) == [20])
    }

    /// As it was seen: the only line was the one of the other session.
    @Test func aPasswordPromptDoesNotGetTheProgramOfTheOtherSession() throws {
        log.recorded = password("/Applications/B", 20, owner: Self.ben, engine: 2)
        for severalUsers in [true, false] {
            let prompt = try #require(try check("SecurityAgent", of: Self.ann, severalUsers: severalUsers).first)
            #expect(prompt.kind == .keychainOrPassword)
            #expect(prompt.accessing == nil && prompt.permission == nil)
        }
    }

    /// `sudo` and installers, and a program that runs as the other user.
    @Test(arguments: [0, 502] as [uid_t]) func theSessionCountsAndNotTheAccountOfTheProgram(_ account: uid_t) throws {
        processes.processes[10]?.user = account
        log.recorded = password("/Applications/A", 10, owner: Self.ann, engine: 1) + keychain("/Applications/B", 20, owner: Self.ben, thread: 2)
        #expect(try check("SecurityAgent", of: Self.ann).map(\.accessing?.pid) == [10])
        #expect(try check("SecurityAgent", of: Self.ben).map(\.accessing?.pid) == [20])
        #expect(try check("SecurityAgent", of: Self.ben).map(\.kind) == [.keychain])
    }

    @Test func aProgramThatHasEndedIsStillOfItsSession() throws {
        log.recorded = password("/Applications/A", 10, owner: Self.ann, engine: 1) + password("/Applications/B", 20, owner: Self.ben, engine: 2)
        processes.processes[10] = nil
        processes.processes[20] = nil
        #expect(try check("SecurityAgent", of: Self.ann).map(\.accessing?.name) == ["A"])
        #expect(try check("SecurityAgent", of: Self.ben).map(\.accessing?.name) == ["B"])
    }

    /// The lines of two threads can be mixed.
    @Test func aKeychainSessionIsTheOneOfItsThread() throws {
        let ann = keychain("/Applications/A", 10, owner: Self.ann, thread: 1), ben = keychain("/Applications/B", 20, owner: Self.ben, thread: 2)
        log.recorded = [ann[0], ben[0], ben[1], ann[1], ben[2], ann[2]]
        #expect(try check("SecurityAgent", of: Self.ann).map(\.accessing?.pid) == [10])
        #expect(try check("SecurityAgent", of: Self.ben).map(\.accessing?.pid) == [20])
        // A prompt of another kind has the same line. It is not of the request before it.
        log.recorded.append(entry("securityd", "Retrieved UID 502 for this session", thread: 1))
        #expect(try check("SecurityAgent", of: Self.ann).map(\.accessing?.pid) == [10])
    }

    @Test func aPrivacyRequestIsOfTheSessionOfItsTccd() throws {
        log.recorded = camera("A", 10, auid: 501, tccd: 114) + camera("B", 20, auid: 502, tccd: 124)
        #expect(try check("UserNotificationCenter", of: Self.ann).map(\.accessing?.pid) == [10])
        #expect(try check("UserNotificationCenter", of: Self.ben).map(\.accessing?.pid) == [20])
    }

    /// The tccd of the system serves all sessions.
    @Test func aPrivacyRequestToTheSystemIsOfTheUserWhoLoggedIn() throws {
        log.recorded = camera("A", 10, auid: 501, euid: 0, tccd: 400)
        #expect(try check("UserNotificationCenter", of: Self.ann).map(\.accessing?.pid) == [10])
        #expect(try check("UserNotificationCenter", of: Self.ben).map(\.confidence) == [.possible])
        // A program that was started outside of any login.
        log.recorded = camera("A", 10, auid: .max, euid: 0, tccd: 400)
        #expect(try check("UserNotificationCenter", of: Self.ann).map(\.accessing) == [nil])
        #expect(try check("UserNotificationCenter", of: Self.ann, severalUsers: false).map(\.accessing?.pid) == [10])
    }

    @Test func automationIsOfTheSessionOfItsTccd() throws {
        log.recorded = [entry("tccd", "Prompting for access to indirect object Finder by A", pid: 114)]
        #expect(try check("UserNotificationCenter", of: Self.ann).map(\.responsible?.name) == ["A"])
        #expect(try check("UserNotificationCenter", of: Self.ben).map(\.confidence) == [.possible])
    }

    @Test func accessibilityIsOfTheUserInTheCheckBeforeIt() throws {
        let asker = tcc("A", 10, auid: 501, euid: 0, role: "accessing="), host = tcc("Host", 5, auid: 502, euid: 502, role: "responsible=")
        let ask = entry("A", "[0x1] activating connection: mach=true listener=false peer=false name=com.apple.universalaccessAuthWarn", pid: 10)
        log.recorded = [entry("tccd", "AUTHREQ_ATTRIBUTION: msgID=10.1, attribution={\(host), \(asker), },"), ask]
        #expect(try check("universalAccessAuthWarn", of: Self.ann).map(\.accessing?.pid) == [10])
        #expect(try check("universalAccessAuthWarn", of: Self.ben).map(\.accessing) == [nil])
        log.recorded = [ask]
        #expect(try check("universalAccessAuthWarn", of: Self.ann).map(\.accessing) == [nil])
        #expect(try check("universalAccessAuthWarn", of: Self.ann, severalUsers: false).map(\.accessing?.pid) == [10])
    }

    @Test func gatekeeperIsOfTheUserInItsLine() throws {
        log.recorded = gatekeeper("com.example.a", 10, of: Self.ann)
        #expect(try check("CoreServicesUIAgent", of: Self.ann).map(\.accessing?.pid) == [10])
        #expect(try check("CoreServicesUIAgent", of: Self.ben).map(\.accessing) == [nil])
        // The only launch is one of the other user.
        log.recorded = gatekeeper("com.example.b", 20, of: Self.ann, launchedFor: Self.ben)
        #expect(try check("CoreServicesUIAgent", of: Self.ann).map(\.accessing) == [nil])
        #expect(try check("CoreServicesUIAgent", of: Self.ben).map(\.accessing) == [nil])
    }

    // MARK: - Unknown

    @Test func withoutALineAboutTheSessionNobodyIsNamed() throws {
        for lines in [password("/Applications/A", 10, owner: nil, engine: 1), keychain("/Applications/A", 10, owner: nil, thread: 1)] {
            log.recorded = lines
            let prompt = try #require(try check("SecurityAgent", of: Self.ann).first)
            #expect(prompt.kind == .keychainOrPassword && prompt.accessing == nil)
            #expect(try check("SecurityAgent", of: Self.ann, severalUsers: false).map(\.accessing?.pid) == [10])
        }
    }

    /// No line tells the user.
    @Test func localNetworkIsNamedOnlyWithOneUser() throws {
        log.recorded = [entry("nehelper", "Local network preference not yet set, prompting for A (com.example.a)")]
        #expect(try check("UserNotificationCenter", of: Self.ann).map(\.confidence) == [.possible])
        #expect(try check("UserNotificationCenter", of: Self.ann).map(\.responsible) == [nil])
        #expect(try check("UserNotificationCenter", of: Self.ann, severalUsers: false).map(\.responsible?.name) == ["A"])
    }

    /// The log still has requests of someone who has logged out. None of them is newer than that.
    @Test func aRequestAfterALogoutIsOfTheOneWhoIsLeft() throws {
        log.recorded = [entry("nehelper", "Local network preference not yet set, prompting for A (com.example.a)")]
        let shown = log.recorded[0].date
        #expect(try check("UserNotificationCenter", of: Self.ann, severalUsers: false, logout: shown + 1).map(\.responsible) == [nil])
        #expect(try check("UserNotificationCenter", of: Self.ann, severalUsers: false, logout: shown - 1).map(\.responsible?.name) == ["A"])
    }

    /// The window can be the one of either.
    @Test func aRequestThatMayBeOfThisSessionLeavesTheOthersWithoutAName() throws {
        let network = [entry("nehelper", "Local network preference not yet set, prompting for B (com.example.b)")]
        log.recorded = network + camera("A", 10, auid: 501, tccd: 114)
        #expect(try check("UserNotificationCenter", of: Self.ann).map(\.confidence) == [.possible])
        #expect(try check("UserNotificationCenter", of: Self.ann, count: 2).allSatisfy { $0.accessing == nil && $0.responsible == nil })
    }

    /// The account of a program of macOS does not take a name from a single user.
    @Test func anAgentOfMacOSItselfCountsAsUnknown() throws {
        log.recorded = password("/Applications/A", 10, owner: Self.ann, engine: 1)
        processes.processes[111]?.user = 92
        #expect(try check("SecurityAgent", of: Self.ann).map(\.accessing) == [nil])
        #expect(try check("SecurityAgent", of: Self.ann, severalUsers: false).map(\.accessing?.pid) == [10])
    }
}
