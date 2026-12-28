import Foundation

/// The output of the `windows` tool.
public enum WindowReport {
    /// A header and one tab-separated line per window, without a final newline.
    public static func text(_ windows: [WindowInfo]) -> String {
        var lines = ["WindowID\tPID\tBundleID\tAppName\tTitle"]
        for w in windows {
            lines.append("\(w.windowID)\t\(w.pid)\t\(w.bundleID)\t\(w.appName)\t\(w.title)")
        }
        return lines.joined(separator: "\n")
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
