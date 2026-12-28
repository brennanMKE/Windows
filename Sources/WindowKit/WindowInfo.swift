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

    public init(windowID: UInt32, pid: Int32, bundleID: String, appName: String,
                title: String, width: Int, height: Int, onScreen: Bool) {
        self.windowID = windowID
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.width = width
        self.height = height
        self.onScreen = onScreen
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
