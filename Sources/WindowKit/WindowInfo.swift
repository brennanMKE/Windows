/// One window, as both tools see it.
///
/// Deliberately not `Codable`: `windows --json` and the shotd protocol report
/// different fields, so each spells out its own (`WindowReport` and
/// `ShotResponse`). Adding a property here changes neither.
public struct WindowInfo: Equatable, Sendable {
    public var windowID: UInt32
    public var pid: Int32
    public var bundleID: String
    public var appName: String
    public var title: String
    public var width: Int
    public var height: Int
    public var onScreen: Bool
    /// The window level: 0 for ordinary windows, higher for those kept in front,
    /// negative for those behind. Nil if the window server did not say.
    public var layer: Int?
    /// The exact position and size, or nil if the window server gave none.
    public var bounds: WindowBounds?

    public init(windowID: UInt32, pid: Int32, bundleID: String, appName: String,
                title: String, width: Int, height: Int, onScreen: Bool,
                layer: Int? = nil, bounds: WindowBounds? = nil) {
        self.windowID = windowID
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.width = width
        self.height = height
        self.onScreen = onScreen
        self.layer = layer
        self.bounds = bounds
    }
}

/// A window's position and size in points. The origin is the top left corner of
/// the main display, so a window on another display can have a negative position.
public struct WindowBounds: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// What the system knows about the process that owns a window.
public struct AppIdentity: Equatable, Sendable {
    public var bundleID: String?
    public var localizedName: String?

    public init(bundleID: String?, localizedName: String?) {
        self.bundleID = bundleID
        self.localizedName = localizedName
    }
}
