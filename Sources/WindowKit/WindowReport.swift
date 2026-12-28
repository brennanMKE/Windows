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
    public static func json(_ windows: [WindowInfo]) throws -> String {
        let array = windows.map { w in
            [
                "windowID": w.windowID,
                "pid": w.pid,
                "bundleID": w.bundleID,
                "appName": w.appName,
                "title": w.title,
            ] as [String: Any]
        }
        let data = try JSONSerialization.data(withJSONObject: array, options: .prettyPrinted)
        return String(decoding: data, as: UTF8.self)
    }
}
