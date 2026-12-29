import Foundation
import WindowKit

/// What macOS showed and logged around one prompt, or around something that is
/// not a prompt. `scripts/record-samples.sh` records them and describes the files.
/// A target of its own, because the tests of WindowKit and of PromptKit use it.
public struct PromptSample: CustomStringConvertible, Sendable {
    public struct Prompt: Decodable, Hashable, Sendable {
        public var kind: String
        /// The one that the prompt names.
        public var program: String
        /// The one that made the request, which can be a command that `program` started.
        public var accessing: String
    }

    public struct Facts: Decodable, Sendable {
        public var macOS: String
        public var build: String
        public var screen: String
        public var sip: Bool
        public var endedBy: String
        /// The prompts that were up when `windows.json` was saved.
        public var prompts: [Prompt]
        /// Those that were up in `windows-after.json`.
        public var promptsAfter: [Prompt]
    }

    /// Such as `macOS-26.6.2/unlocked/camera`.
    public var name: String
    public var folder: URL
    public var facts: Facts

    public var description: String { name }

    public func text(_ file: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
    }

    public func windows(_ file: String = "windows.json") throws -> [WindowInfo] {
        try PromptSample.windows(json: text(file))
    }

    public var windowFiles: [String] {
        get throws {
            try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasPrefix("windows") }.sorted()
        }
    }

    public static let root = Bundle.module.resourceURL!

    public static let all: [PromptSample] = {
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
    public static func windows(json: String) throws -> [WindowInfo] {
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
