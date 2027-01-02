import AppKit
import ArgumentParser
import PromptLabKit

extension PromptKind: ExpressibleByArgument {}

@main
struct PromptLab: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "PromptLab",
        abstract: "Ask macOS for one permission, so that its real prompt appears. Runs only in a VM.",
        discussion: """
            Start the app bundle with `open` or launchd, so that macOS charges the request to \
            PromptLab and not to the program that started it. It writes one JSON line when it \
            asks and one when it has the answer.

            Exit codes: 0 answered, 64 wrong usage, 77 refused because this is not a VM.
            """
    )

    @Argument(help: "What to ask for.")
    var kind: PromptKind

    @Option(help: "The folder to read, for removable-volumes.")
    var path: String?

    @Flag(help: "Keep running after the answer, as most apps do. Some requests return at once.")
    var stay = false

    func validate() throws {
        if kind.needsPath != (path != nil) {
            throw ValidationError(kind.needsPath ? "\(kind.rawValue) needs --path." : "--path does not go with \(kind.rawValue).")
        }
    }

    func run() throws {
        let kind = kind, stay = stay
        let requests: Requests
        do {
            requests = Requests(permit: try VMPermit.check(flag: VMPermit.systemFlag()), path: path)
        } catch {
            log(LabEvent(.refused, kind: kind, time: .now, pid: getpid(), detail: "\(error)"))
            throw ExitCode(77)
        }

        // Off the main thread, because some requests block until the answer.
        Task.detached {
            let before = requests.status(kind)
            log(LabEvent(.asking, kind: kind, time: .now, pid: getpid(), statusBefore: before))
            let clock = ContinuousClock()
            let start = clock.now
            let answer = await requests.ask(kind)
            let seconds = (clock.now - start) / .seconds(1)
            log(LabEvent(
                .answered, kind: kind, time: .now, pid: getpid(), statusBefore: before,
                statusAfter: requests.status(kind), answer: answer, seconds: seconds
            ))
            if !stay { Foundation.exit(0) }
        }
        MainActor.assumeIsolated { NSApplication.shared.run() }
    }
}

/// Written at once, so that a test can read `asking` while the prompt is up.
private func log(_ event: LabEvent) {
    guard let line = try? event.line() else { return }
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}
