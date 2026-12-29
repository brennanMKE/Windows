// PromptProbe: what PromptKit says about this Mac's screen, as the detector that
// scripts/verify.sh tests.
//
//   PromptProbe                 one check: {"prompts": [...]}
//   PromptProbe watch SECONDS   the same line each time something changes, with
//                               "seconds" since the start
//
// For the VM tests only. install.sh leaves it out. It only looks: it asks for no
// permission and answers nothing.

import Foundation
import PromptKit

struct Report: Encodable {
    struct Entry: Encodable, Equatable {
        var windowID: UInt32
        var kind: PromptKind
        var confidence: Confidence
        var permission: String?
        /// Who a person would say is asking: the app that macOS holds responsible, or
        /// the asking program if the log names no such app.
        var program: String?
        var accessing, requesting, responsible: PromptProcess?

        init(_ prompt: Prompt) {
            windowID = prompt.windowID
            kind = prompt.kind
            confidence = prompt.confidence
            permission = prompt.permission
            // The name of an app that is a script is not known, but its ID is.
            program = prompt.responsible?.name ?? prompt.accessing?.name ?? prompt.accessing?.identifier
            accessing = prompt.accessing
            requesting = prompt.requesting
            responsible = prompt.responsible
        }
    }

    var seconds: Double?
    var prompts: [Entry]

    func write() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        FileHandle.standardOutput.write(try encoder.encode(self) + Data("\n".utf8))
    }
}

func note(_ error: (any Error)?) {
    if let error { FileHandle.standardError.write(Data("log: \(error)\n".utf8)) }
}

var detector = PromptDetector()
let arguments = CommandLine.arguments.dropFirst()
if arguments.isEmpty {
    try Report(prompts: detector.check().map(Report.Entry.init)).write()
    note(detector.logError)
} else if arguments.first == "watch", let seconds = arguments.last.flatMap(Double.init) {
    let clock = ContinuousClock(), start = clock.now
    var last: [Report.Entry]?
    while clock.now - start < .seconds(seconds) {
        let prompts = try detector.look().map(Report.Entry.init)
        if prompts != last { try Report(seconds: (clock.now - start) / .seconds(1), prompts: prompts).write() }
        last = prompts
        if detector.wantsLog {
            detector.readLog()
            note(detector.logError)
        } else {
            usleep(200_000)
        }
    }
} else {
    FileHandle.standardError.write(Data("Usage: PromptProbe [watch SECONDS]\n".utf8))
    exit(64)
}
