import CoreGraphics
import Foundation
@testable import WindowKit

/// A window dictionary shaped like the window server's. Numbers are `NSNumber`
/// on purpose: the parser's `as? UInt32` works on those, and would fail on a
/// Swift `Int` stored in an `Any`.
func rawWindow(id: Int? = 1, pid: Int? = 100, owner: String? = "Example", title: String? = "Document",
               x: Double = 0, y: Double = 0, width: Double = 800, height: Double = 600,
               layer: Int? = 0) -> RawWindow {
    var w: RawWindow = [
        kCGWindowBounds as String: [
            "X": NSNumber(value: x), "Y": NSNumber(value: y),
            "Width": NSNumber(value: width), "Height": NSNumber(value: height),
        ],
        kCGWindowIsOnscreen as String: NSNumber(value: true),
    ]
    if let id { w[kCGWindowNumber as String] = NSNumber(value: id) }
    if let pid { w[kCGWindowOwnerPID as String] = NSNumber(value: pid) }
    if let owner { w[kCGWindowOwnerName as String] = owner }
    if let title { w[kCGWindowName as String] = title }
    if let layer { w[kCGWindowLayer as String] = NSNumber(value: layer) }
    return w
}

func window(id: UInt32 = 1, pid: Int32 = 100, bundleID: String = "com.example.app",
            appName: String = "Example", title: String = "Document",
            width: Int = 800, height: Int = 600,
            layer: Int? = nil, bounds: WindowBounds? = nil) -> WindowInfo {
    WindowInfo(windowID: id, pid: pid, bundleID: bundleID, appName: appName,
               title: title, width: width, height: height, onScreen: true,
               layer: layer, bounds: bounds)
}

func request(_ json: String) throws -> ShotRequest {
    try ShotRequest(data: Data(json.utf8))
}

/// Runs `body` with a new directory that is deleted afterwards.
func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("WindowKitTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try body(dir)
}
