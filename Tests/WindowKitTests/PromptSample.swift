import Foundation
import Testing
@testable import WindowKit

/// What macOS showed and logged around one prompt, or around something that is
/// not a prompt. `scripts/record-samples.sh` records them and describes the files.
struct PromptSample: CustomTestStringConvertible {
    struct Prompt: Decodable, Hashable {
        var kind: String
        var program: String
    }

    struct Facts: Decodable {
        var macOS: String
        var build: String
        var screen: String
        var sip: Bool
        var endedBy: String
        /// The prompts that were up when `windows.json` was saved.
        var prompts: [Prompt]
        /// Those that were up in `windows-after.json`.
        var promptsAfter: [Prompt]
    }

    /// Such as `macOS-26.6.2/unlocked/camera`.
    var name: String
    var folder: URL
    var facts: Facts

    var testDescription: String { name }

    func text(_ file: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
    }

    func windows(_ file: String = "windows.json") throws -> [WindowInfo] {
        try PromptSample.windows(json: text(file))
    }

    var windowFiles: [String] {
        get throws {
            try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasPrefix("windows") }.sorted()
        }
    }

    static let root = Bundle.module.resourceURL!.appendingPathComponent("PromptSamples")

    static let all: [PromptSample] = {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        return (files?.allObjects as? [URL] ?? [])
            .filter { $0.lastPathComponent == "sample.json" }
            .map { file in
                let folder = file.deletingLastPathComponent()
                do {
                    let facts = try JSONDecoder().decode(Facts.self, from: Data(contentsOf: file))
                    let name = folder.pathComponents.suffix(3).joined(separator: "/")
                    return PromptSample(name: name, folder: folder, facts: facts)
                } catch {
                    fatalError("\(file.path): \(error)")
                }
            }
            .sorted { $0.name < $1.name }
    }()

    /// Reads the output of `windows --json`.
    static func windows(json: String) throws -> [WindowInfo] {
        struct Entry: Decodable {
            struct Bounds: Decodable { var x, y, width, height: Double }
            var windowID: UInt32
            var pid: Int32
            var bundleID, appName, title: String
            var layer: Int?
            var bounds: Bounds?
        }
        return try JSONDecoder().decode([Entry].self, from: Data(json.utf8)).map { entry in
            WindowInfo(
                windowID: entry.windowID, pid: entry.pid, bundleID: entry.bundleID,
                appName: entry.appName, title: entry.title,
                width: Int(entry.bounds?.width ?? 0), height: Int(entry.bounds?.height ?? 0),
                onScreen: true, layer: entry.layer,
                bounds: entry.bounds.map {
                    WindowBounds(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
                })
        }
    }
}
