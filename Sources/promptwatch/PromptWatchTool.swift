import ArgumentParser
import Foundation
import PromptKit

@main
struct PromptWatchTool: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "promptwatch",
        abstract: "Tell when macOS shows a permission prompt, and when it is gone",
        discussion: """
            It only looks. It answers no prompt, needs no permission and raises no prompt. \
            docs/promptwatch-events.md in its repository describes the output.
            """,
        version: "1.2.0",
        subcommands: [Watch.self, Check.self])
}

struct Format: ParsableArguments {
    @Flag(name: .long, help: "Write one JSON object per line. Required, because there is no other format yet.")
    var json = false

    func validate() throws {
        guard json else { throw ValidationError("Add --json. There is no other format yet.") }
    }
}

struct Watch: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Write a line for each prompt that appears, changes or clears",
        discussion: """
            Runs until it gets SIGTERM, SIGINT or SIGHUP, and then exits with 128 and the \
            signal's number, or until its output is closed, and then exits with 0.
            """)

    @OptionGroup var format: Format

    @Option(name: .long, help: ArgumentHelp("Seconds between two looks, from 0.1 to 3600.", valueName: "seconds"))
    var interval = 1.0

    @Option(name: .long, help: ArgumentHelp(
        "Run this program for each event, with the event's line as its input and without arguments. A path, not a shell command.",
        valueName: "program"))
    var onEvent: String?

    func validate() throws {
        guard (0.1...3600).contains(interval) else { throw ValidationError("--interval must be from 0.1 to 3600.") }
        if let onEvent {
            var isFolder: ObjCBool = false
            guard onEvent.contains("/"), FileManager.default.isExecutableFile(atPath: onEvent),
                  FileManager.default.fileExists(atPath: onEvent, isDirectory: &isFolder), !isFolder.boolValue else {
                throw ValidationError("--on-event needs the path of a program, such as /usr/local/bin/notify.")
            }
        }
    }

    func run() {
        Ending.watch()
        let wake = DispatchSemaphore(value: 0)
        let logReader = LogReader(wake: wake)
        let hook = onEvent.map(Hook.init)
        var detector = PromptDetector(), watch = PromptWatch()
        while true {
            autoreleasepool {
                if let (read, result) = logReader.takeResult() {
                    detector.finish(read, with: result)
                    if let error = detector.logError { note("the log could not be read: \(error)") }
                }
                let prompts = try? detector.look()
                for event in watch.events(for: prompts, gap: detector.gap, at: Date()) {
                    let line = Output.write(event)
                    hook?.run(line)
                }
                if prompts != nil, !logReader.isBusy, let read = detector.nextRead() { logReader.start(read) }
            }
            // Counts from now, so a slow look never leads to a busy loop. Not the time of
            // day, which can jump.
            _ = wake.wait(timeout: .now() + interval)
        }
    }
}

struct Check: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Write a line for each prompt that is open now, and end",
        discussion: """
            Exit codes: 0 if at least one is open, 1 if none is, 2 if that cannot be told \
            because the windows could not be listed, or because none is seen and the screen is \
            locked or shows another session or the login window, and 64 for wrong usage. Without \
            a prompt it takes a moment, and with one it reads the log for up to about ten seconds.
            """)

    @OptionGroup var format: Format

    func run() {
        Ending.watch()
        var detector = PromptDetector(), watch = PromptWatch()
        let prompts = try? detector.check(limit: 10)
        if let error = detector.logError { note("the log could not be read: \(error)") }
        for event in watch.events(for: prompts, gap: detector.gap, at: Date()) { Output.write(event) }
        let code: Int32 = switch prompts {
        case nil: 2
        case let prompts? where !prompts.isEmpty: 0
        default: detector.isComplete ? 1 : 2
        }
        Children.endAll(andExit: code)
    }
}

/// For a person. Nothing else goes to stderr.
func note(_ text: String) {
    FileHandle.standardError.write(Data("promptwatch: \(text)\n".utf8))
}
