import Foundation
import Testing
@testable import PromptKit

/// Rules that the samples do not reach. The lines have the recorded form.
@Suite struct PromptLogTests {
    static let start = Date(timeIntervalSince1970: 1_798_000_000)

    /// One entry each 100 ms.
    private func requests(_ lines: [(process: String, thread: UInt64, message: String)]) -> [PromptRequest] {
        PromptLog.openRequests(in: lines.enumerated().map { index, line in
            LogEntry(date: Self.start + Double(index) / 10, process: line.process, pid: 400, thread: line.thread, message: line.message)
        })
    }

    static func tccd(_ process: String, _ pid: Int, role: String = "", path: String? = nil) -> String {
        "\(role){TCCDProcess: identifier=\(process), pid=\(pid), auid=501, euid=501, binary_path=\(path ?? "/Applications/\(process)")}"
    }
    static func attribution(_ id: String, _ processes: String...) -> String {
        "AUTHREQ_ATTRIBUTION: msgID=\(id), attribution={\(processes.map { $0 + ", " }.joined())},"
    }
    static func prompting(_ id: String, _ service: String, _ process: String, _ pid: Int) -> String {
        "AUTHREQ_PROMPTING: msgID=\(id), service=\(service), subject=Sub:{\(process)}\(tccd(process, pid, role: "Resp:")),"
    }
    static func result(_ id: String) -> String {
        "AUTHREQ_RESULT: msgID=\(id), authValue=0, authReason=2, authVersion=1, desired_auth=0, error=(null),"
    }

    /// A busy Mac logs thousands of checks that have nothing to do with a prompt. This took
    /// 4.6 seconds when each line had its patterns made anew, and takes a third of one now.
    @Test func aBusyLogIsSearchedQuickly() {
        let entries = (0..<2500).flatMap { index in
            let id = "9.\(index)", process = Self.tccd("Example", 10)
            return [
                ("tccd", Self.attribution(id, "responsible=" + process, "accessing=" + process, "requesting=" + process)),
                ("tccd", Self.result(id)),
                ("tccd", "REQUEST: tccd_uid=501, sender_pid=10, sender_auid=501, sender_euid=501, function=TCCAccessRequestIndirect, msgID=\(id)"),
                ("authd", "Process /usr/libexec/example (PID 10) evaluates 1 rights with flags 00000003 (engine \(index), token 21): (\n    \"system.example\"\n)"),
            ].map { LogEntry(date: Self.start + Double(index) / 100, process: $0.0, pid: 400, thread: 1, message: $0.1) }
        }
        // The time of this thread only, because other tests run at the same time.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        #expect(PromptLog.openRequests(in: entries) == [])
        #expect(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9 < 1.5)
    }

    @Test func aWaitingRequestIsNotTheOneOnTheScreen() {
        let first = [("tccd", UInt64(1), Self.prompting("10.1", "kTCCServiceCamera", "A", 10)),
                     ("tccd", 2, Self.prompting("20.1", "kTCCServiceMicrophone", "B", 20))]
        #expect(requests(first).map(\.kind) == [.camera])
        // Its turn has not come before it is logged again.
        #expect(requests(first + [("tccd", 1, Self.result("10.1"))]) == [])
        let next = requests(first + [("tccd", 1, Self.result("10.1")),
                                     ("tccd", 2, Self.prompting("20.1", "kTCCServiceMicrophone", "B", 20))])
        #expect(next.map(\.kind) == [.microphone])
        #expect(next.first?.shown == Self.start + 0.3)
    }

    /// The one before it can be too old to be in the part of the log that was read.
    @Test func aDelayedRequestIsNotOnTheScreen() {
        #expect(requests([("tccd", 2, Self.prompting("20.1", "kTCCServiceCamera", "B", 20)),
                          ("tccd", 2, "Delaying prompt for Sub:{B}")]) == [])
    }

    @Test func theRequestingProcessAsksForItselfIfThereIsNoOther() throws {
        let request = try #require(requests([
            ("tccd", 1, Self.attribution("10.1", Self.tccd("Host", 5, role: "responsible="), Self.tccd("tool", 10, role: "requesting="))),
            ("tccd", 1, Self.prompting("10.1", "kTCCServiceAddressBook", "Host", 5)),
        ]).first)
        #expect(request.accessing?.pid == 10)
        #expect(request.requesting?.pid == 10)
        #expect(request.responsible?.pid == 5)
        #expect(request.isComplete)
    }

    @Test func anAskerWithoutAResponsibleAppIsItsOwn() throws {
        let line = LogEntry(date: Self.start, process: "A", pid: 10, thread: 1, message:
            "[0x1] activating connection: mach=true listener=false peer=false name=com.apple.universalaccessAuthWarn")
        let check = LogEntry(date: Self.start, process: "tccd", pid: 400, thread: 1, message:
            Self.attribution("10.1", Self.tccd("A", 10, role: "requesting=")))
        let request = try #require(PromptLog.openRequests(in: [check, line, line]).first)
        #expect(request.responsible?.pid == 10)
        // Without the check before it, nothing is known.
        #expect(PromptLog.openRequests(in: [line]).map(\.responsible) == [nil])
        #expect(PromptLog.openRequests(in: [line]).map(\.accessing?.pid) == [10])
    }

    /// WindowServer checks the program as well, and that line can come between.
    @Test func anothersCheckDoesNotReplaceTheProgramsOwn() throws {
        let host = Self.tccd("Host", 5, role: "responsible="), tool = Self.tccd("tool", 400, role: "accessing=")
        let found = requests([
            ("tccd", 1, Self.attribution("10.1", host, tool, Self.tccd("tool", 400, role: "requesting="))),
            ("tccd", 2, Self.attribution("19.7", host, tool, Self.tccd("WindowServer", 19, role: "requesting="))),
            ("tool", 1, Self.warning),
        ])
        #expect(found.map(\.kind) == [.accessibility])
        #expect(found.map(\.requesting?.pid) == [400])
        #expect(found.map(\.responsible?.pid) == [5])
    }

    static let warning = "[0x1] activating connection: mach=true listener=false peer=false name=com.apple.universalaccessAuthWarn"
    static func context(_ id: String, _ service: String, preflight: String = "no") -> String {
        "AUTHREQ_CTX: msgID=\(id), function=<private>, service=\(service), preflight=\(preflight), query=1, client_dict=(null), daemon_dict=<private>"
    }

    /// The same program of macOS draws these as the prompt for Accessibility.
    @Test(arguments: [("kTCCServiceScreenCapture", PromptKind.screenRecording), ("kTCCServiceListenEvent", .inputMonitoring),
                      ("kTCCServiceOfTheFuture", .privacy)])
    func tccdAsksForSomePromptsItself(_ service: String, _ kind: PromptKind) throws {
        let found = requests([
            // Another thread has a check of its own at the same time.
            ("tccd", 2, Self.context("20.1", "kTCCServiceCamera")),
            ("tccd", 1, Self.context("10.1", service)),
            ("tccd", 1, Self.attribution("10.1", Self.tccd("Host", 5, role: "responsible="),
                                         Self.tccd("tool", 10, role: "accessing="), Self.tccd("replayd", 3, role: "requesting="))),
            ("tccd", 1, Self.warning),
            ("tccd", 1, Self.result("10.1")),
        ])
        #expect(found.map(\.kind) == [kind])
        #expect(found.map(\.permission) == [service])
        #expect(found.map(\.owner) == [.accessibilityWarning])
        let request = try #require(found.first)
        #expect([request.accessing?.pid, request.requesting?.pid, request.responsible?.pid] == [10, 3, 5])
        #expect(request.isComplete)
    }

    /// Then it is a prompt, but not for Accessibility, and not one of tccd's own.
    @Test func withoutItsCheckNobodyIsNamed() {
        func isUnknown(_ lines: [(String, UInt64, String)]) -> Bool {
            let found = requests(lines.map { (process: $0.0, thread: $0.1, message: $0.2) })
            return found.map(\.kind) == [.privacy] && found.map(\.permission) == [nil]
                && found.map(\.accessing) == [nil] && found.map(\.responsible) == [nil] && found.map(\.isComplete) == [false]
        }
        let service = "kTCCServiceScreenCapture"
        #expect(isUnknown([("tccd", 1, Self.warning)]))
        #expect(isUnknown([("tccd", 2, Self.context("10.1", service)), ("tccd", 1, Self.warning)]))
        #expect(isUnknown([("tccd", 1, Self.context("10.1", service)), ("tccd", 1, Self.result("10.1")), ("tccd", 1, Self.warning)]))
        #expect(isUnknown([("tccd", 1, Self.context("10.1", service, preflight: "yes")), ("tccd", 1, Self.warning)]))
    }

    @Test func aRequestWithoutItsAttributionHasOnlyTheResponsibleProcess() throws {
        let request = try #require(requests([("tccd", 1, Self.prompting("10.1", "kTCCServiceCamera", "Host", 5))]).first)
        #expect(request.responsible == LoggedProcess(pid: 5, identifier: "Host", path: "/Applications/Host"))
        #expect(request.accessing == nil)
        #expect(!request.isComplete)
    }

    /// A program can have any path, so also one that looks like more of the line.
    @Test func aPathCannotPutAnotherProcessIntoTheLine() throws {
        let fake = "/tmp/x}, accessing={TCCDProcess: identifier=com.example.other, pid=99, auid=501, euid=501, binary_path=/bin/ls"
        let request = try #require(requests([
            ("tccd", 1, Self.attribution("10.1", Self.tccd("Host", 5, role: "responsible=", path: fake),
                                         Self.tccd("tool", 10, role: "accessing="), Self.tccd("sandboxd", 3, role: "requesting="))),
            ("tccd", 1, Self.prompting("10.1", "kTCCServiceCamera", "Host", 5)),
        ]).first)
        #expect(request.accessing == nil)
        #expect(request.requesting == nil)
    }

    @Test(arguments: [
        ("kTCCServiceSystemPolicyDownloadsFolder", PromptKind.folder), ("kTCCServiceSystemPolicyRemovableVolumes", .removableVolumes),
        ("kTCCServicePhotos", .privacy), ("kTCCServiceOfTheFuture", .privacy),
    ])
    func aServiceGivesTheKind(_ service: String, _ kind: PromptKind) {
        let found = requests([("tccd", 1, Self.prompting("10.1", service, "A", 10))])
        #expect(found.map(\.kind) == [kind])
        #expect(found.map(\.permission) == [service])
    }

    private let request = "REQUEST: tccd_uid=501, sender_pid=426, sender_uid=501, sender_auid=501, function=TCCAccessRequestIndirect, msgID=426.3"

    @Test func automationIsNotTheAppThatIsControlled() throws {
        let finder = "AttributionChain: \(Self.tccd("Finder", 426, role: "accessing=")), \(Self.tccd("Finder", 426, role: "requesting=")),"
        let asker = "AttributionChain: \(Self.tccd("Host", 5, role: "responsible=")), \(Self.tccd("tool", 10, role: "accessing=")), \(Self.tccd("Finder", 426, role: "requesting=")),"
        let lines = [("tccd", UInt64(1), request), ("tccd", 1, finder), ("tccd", 1, asker),
                     ("tccd", 2, finder.replacingOccurrences(of: "426", with: "7")),
                     ("tccd", 1, "Prompting for access to indirect object Finder by Host")]
        let found = try #require(requests(lines).first)
        #expect(found.kind == .automation)
        #expect([found.accessing?.pid, found.requesting?.pid, found.responsible?.pid] == [10, 426, 5])
        #expect(requests(lines + [("tccd", 1, "REPLY: (501) function=TCCAccessRequestIndirect, msgID=426.3")]) == [])
    }

    @Test func automationWithoutItsChainHasANameAtMost() {
        func name(_ text: String) -> LoggedProcess? {
            requests([("tccd", 1, request), ("tccd", 1, "Prompting for access to indirect object \(text)")]).first?.responsible
        }
        #expect(name("Finder by Host") == LoggedProcess(name: "Host"))
        #expect(name("Side by Side by Host") == nil)
    }

    @Test func theSameProgramCanAskForTheKeychainAgain() {
        let ask = "displaying keychain prompt for /bin/a (1)(77)"
        let lines = [("securityd", UInt64(1), ask), ("securityd", 1, ask + "; ACL: item")]
        #expect(requests(lines).map(\.accessing) == [LoggedProcess(pid: 77, path: "/bin/a (1)")])
        #expect(requests(lines + [("securityd", 1, "user approved 'allow' for /bin/a (1)(77)")]) == [])
        #expect(requests(lines + [("securityd", 1, "user did not approve 'allow' for /bin/a (1)(77): CssmError: x")]) == [])
    }

    @Test func aPasswordPromptEndsWithItsStep() {
        let ask = [("authd", UInt64(1), "Process /bin/a (PID 77) evaluates 2 rights with flags 00000003 (engine 9, token 1): (\n    \"one.right\",\n    \"two.right\"\n)"),
                   ("authd", 1, "engine 9: running mechanism builtin:authenticate (1 of 3)")]
        let found = requests(ask)
        #expect(found.map(\.kind) == [.password])
        #expect(found.map(\.permission) == [nil])
        #expect(found.map(\.accessing) == [LoggedProcess(pid: 77, path: "/bin/a")])
        #expect(requests(Array(ask.dropFirst())).map(\.accessing) == [nil])
        for end in ["engine 9: running mechanism builtin:authenticate,privileged (2 of 3)",
                    "Evaluate cancelled or failed -60006 (engine 9)"] {
            #expect(requests(ask + [("authd", 1, end)]) == [])
        }
        #expect(requests(ask + [("authd", 1, "Evaluate cancelled or failed -60006 (engine 90)")]).count == 1)
    }

    /// The answer does not say whose it is.
    @Test func ofTwoLocalNetworkRequestsNoneIsNamedAfterOneAnswer() {
        let ask = [("nehelper", UInt64(1), "Local network preference not yet set, prompting for A (com.example.a)"),
                   ("nehelper", 2, "Local network preference not yet set, prompting for B (com.example.b)")]
        #expect(requests(ask).map(\.responsible?.name) == ["A", "B"])
        let after = requests(ask + [("nehelper", 1, "User responded with local network: 0")])
        #expect(after.map(\.responsible) == [nil])
        #expect(after.map(\.kind) == [.localNetwork])
    }

    @Test func gatekeeperTakesTheProcessOnlyIfThereIsOne() {
        func launch(_ pid: Int) -> (String, UInt64, String) {
            ("CoreServicesUIAgent", 5, "LAUNCH: Successful launched 0x0-0x51051 pid=\(pid) com.example.app (quarantined)  '<private>'")
        }
        let ask = [("syspolicyd", UInt64(1), "present prompt: uid=501, conn=yes, type=NotDeveloperID, op.ident=AB-1, info.ident=CD-2, info={<private>}"),
                   ("syspolicyd", 1, "Prompt shown (6, 0), waiting for response: PST: (path: ab), (team: (null)), (id: (null)), (bundle_id: (null))")]
        #expect(requests([launch(7)] + ask).map(\.accessing?.pid) == [7])
        #expect(requests([launch(7), launch(8)] + ask).map(\.accessing) == [nil])
        let ended = ("syspolicyd", UInt64(1), "Terminating process due to Gatekeeper rejection: 7, <private>")
        #expect(requests([launch(7), ended, launch(8)] + ask).map(\.accessing?.pid) == [8])
        #expect(requests(ask + [("syspolicyd", 3, "handle prompt response=Cancel, op.ident=AB-1, info.ident=CD-2")]) == [])
    }

    @Test func linesOfAnotherFormAreNoPrompt() {
        #expect(requests([("tccd", 1, "AUTHREQ_PROMPTING: id 10, camera"), ("securityd", 1, "displaying keychain prompt"),
                          ("authd", 1, "engine x: running"), ("nehelper", 1, "Local network preference not yet set"),
                          ("syspolicyd", 1, "Prompt shown"), ("example", 1, Self.prompting("1.1", "kTCCServiceCamera", "A", 1))]) == [])
    }
}
