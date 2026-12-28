import Foundation

/// The output of the `windows` tool.
public enum WindowReport {
    /// A header and one tab-separated line per window, without a final newline.
    /// Each tab or line break inside a field becomes a space, so every window is
    /// one line of five fields. JSON keeps the original text.
    public static func text(_ windows: [WindowInfo]) -> String {
        var lines = ["WindowID\tPID\tBundleID\tAppName\tTitle"]
        for w in windows {
            lines.append("\(w.windowID)\t\(w.pid)\t\(field(w.bundleID))\t\(field(w.appName))\t\(field(w.title))")
        }
        return lines.joined(separator: "\n")
    }

    private static let separators = CharacterSet.newlines.union(["\t"])

    private static func field(_ text: String) -> String {
        // By scalar, because a CR LF pair is a single Character.
        String(String.UnicodeScalarView(text.unicodeScalars.map { separators.contains($0) ? " " : $0 }))
    }

    /// Pretty-printed JSON. Other scripts match its text, including the ` : `
    /// between a key and its value, so the formatting is part of the interface.
    /// Keys are sorted, so the same windows always give the same text.
    public static func json(_ windows: [WindowInfo]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(windows.map(Entry.init)), as: UTF8.self)
    }

    /// One window as `windows --json` reports it. The property names are the
    /// field names. `layer` and `bounds` are left out when they are not known.
    private struct Entry: Encodable {
        var windowID: UInt32
        var pid: Int32
        var bundleID: String
        var appName: String
        var title: String
        var layer: Int?
        var bounds: Bounds?

        struct Bounds: Encodable {
            var x, y, width, height: Double
        }

        init(_ w: WindowInfo) {
            windowID = w.windowID
            pid = w.pid
            bundleID = w.bundleID
            appName = w.appName
            title = w.title
            layer = w.layer
            bounds = w.bounds.map { Bounds(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        }
    }
}
