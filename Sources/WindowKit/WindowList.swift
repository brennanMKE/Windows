import AppKit
import CoreGraphics
import Foundation

/// A window dictionary as `CGWindowListCopyWindowInfo` returns it.
public typealias RawWindow = [String: Any]

/// How to read the window list. The two tools want different things from it.
public struct WindowListOptions: Equatable, Sendable {
    public var excludesDesktopElements: Bool
    /// Windows narrower or shorter than this are dropped. 0 keeps them all.
    public var minimumSide: Int
    /// Use the running application's name when the window has no owner name.
    public var fallsBackToLocalizedName: Bool
    /// Sort by area, largest first. Otherwise keep the window server's order.
    public var sortsLargestFirst: Bool

    /// Every on-screen window, in window-server order. Used by `windows`.
    public static let everything = WindowListOptions(
        excludesDesktopElements: false, minimumSide: 0,
        fallsBackToLocalizedName: false, sortsLargestFirst: false)

    /// Windows someone might want an image of. Used by `shotd`.
    ///
    /// The minimum size skips the 1x1 and zero-size helper windows every app
    /// leaves lying around; they are never what anyone meant to capture.
    ///
    /// Largest first: for an app with a main window and a palette, the main
    /// window is almost always the intended target.
    public static let captureTargets = WindowListOptions(
        excludesDesktopElements: true, minimumSide: 40,
        fallsBackToLocalizedName: true, sortsLargestFirst: true)
}

public enum WindowList {
    /// Turns raw window dictionaries into windows. Entries without a window
    /// number or owner PID are skipped.
    ///
    /// `excludesDesktopElements` is not applied here: only the window server
    /// knows which windows are desktop elements, so `rawWindows` asks it.
    public static func parse(_ raw: [RawWindow], options: WindowListOptions,
                             appForPID: (Int32) -> AppIdentity?) -> [WindowInfo] {
        var out: [WindowInfo] = []
        for w in raw {
            guard let wid = w[kCGWindowNumber as String] as? UInt32,
                  let pid = w[kCGWindowOwnerPID as String] as? Int32 else { continue }
            let bounds = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let width = wholePoints(bounds["Width"])
            let height = wholePoints(bounds["Height"])
            if width < options.minimumSide || height < options.minimumSide { continue }

            let app = appForPID(pid)
            let fallbackName = options.fallsBackToLocalizedName ? app?.localizedName : nil
            out.append(WindowInfo(
                windowID: wid,
                pid: pid,
                bundleID: app?.bundleID ?? "<none>",
                appName: (w[kCGWindowOwnerName as String] as? String) ?? fallbackName ?? "<unknown>",
                title: (w[kCGWindowName as String] as? String) ?? "",
                width: width,
                height: height,
                onScreen: (w[kCGWindowIsOnscreen as String] as? Bool) ?? false,
                layer: w[kCGWindowLayer as String] as? Int,
                bounds: exactBounds(bounds)
            ))
        }
        guard options.sortsLargestFirst else { return out }
        return out.sorted { ($0.width * $0.height) > ($1.width * $1.height) }
    }

    /// The windows owned by an exact bundle ID and/or a case-insensitive app
    /// name. A nil filter matches everything.
    public static func filter(_ windows: [WindowInfo], bundleID: String?,
                              appName: String?) -> [WindowInfo] {
        windows.filter { window in
            if let bundleID, window.bundleID != bundleID { return false }
            if let appName, window.appName.caseInsensitiveCompare(appName) != .orderedSame {
                return false
            }
            return true
        }
    }

    private static func wholePoints(_ value: Any?) -> Int {
        Int(exactly: ((value as? Double) ?? 0).rounded(.towardZero)) ?? 0
    }

    /// Nil unless all four numbers are there. JSON has no infinity or NaN, so one
    /// of those would make the whole report fail.
    private static func exactBounds(_ raw: [String: Any]) -> WindowBounds? {
        guard let x = raw["X"] as? Double, let y = raw["Y"] as? Double,
              let width = raw["Width"] as? Double, let height = raw["Height"] as? Double,
              [x, y, width, height].allSatisfy(\.isFinite) else { return nil }
        return WindowBounds(x: x, y: y, width: width, height: height)
    }

    // MARK: - Live

    /// The on-screen windows from the window server, or nil if it gave none.
    public static func rawWindows(excludingDesktopElements: Bool) -> [RawWindow]? {
        var opts: CGWindowListOption = [.optionOnScreenOnly]
        if excludingDesktopElements { opts.insert(.excludeDesktopElements) }
        return CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [RawWindow]
    }

    public static func runningApp(pid: Int32) -> AppIdentity? {
        NSRunningApplication(processIdentifier: pid).map {
            AppIdentity(bundleID: $0.bundleIdentifier, localizedName: $0.localizedName)
        }
    }

    /// The windows on screen now, or nil if the window server gave no list.
    public static func current(_ options: WindowListOptions) -> [WindowInfo]? {
        rawWindows(excludingDesktopElements: options.excludesDesktopElements).map {
            parse($0, options: options, appForPID: runningApp)
        }
    }
}
