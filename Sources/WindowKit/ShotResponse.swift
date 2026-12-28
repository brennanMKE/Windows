import Foundation

/// The JSON that shotd writes back.
public enum ShotResponse {
    /// One window as the shotd protocol reports it.
    public static func fields(_ w: WindowInfo) -> [String: Any] {
        [
            "windowID": w.windowID,
            "pid": w.pid,
            "bundleID": w.bundleID,
            "appName": w.appName,
            "title": w.title,
            "width": w.width,
            "height": w.height,
            "onScreen": w.onScreen,
        ]
    }

    public static func data(_ payload: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }
}
