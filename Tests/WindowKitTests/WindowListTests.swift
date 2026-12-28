import CoreGraphics
import Foundation
import Testing
@testable import WindowKit

@Suite struct WindowListTests {
    private let example = AppIdentity(bundleID: "com.example.app", localizedName: "Localized")

    @Test func parsesEveryField() {
        let out = WindowList.parse([rawWindow(id: 7, pid: 42, x: -1200, y: 25.5, width: 800.9, height: 600, layer: 3)],
                                   options: .everything) { pid in
            pid == 42 ? example : nil
        }
        #expect(out == [window(id: 7, pid: 42, layer: 3,
                               bounds: WindowBounds(x: -1200, y: 25.5, width: 800.9, height: 600))])
    }

    @Test func aWindowWithoutLayerOrBoundsIsKept() {
        var noBounds = rawWindow(id: 1, layer: nil)
        noBounds[kCGWindowBounds as String] = nil
        var partial = rawWindow(id: 2)
        partial[kCGWindowBounds as String] = ["Width": NSNumber(value: 800.0), "Height": NSNumber(value: 600.0)]
        let infinite = rawWindow(id: 3, x: .infinity)
        let out = WindowList.parse([noBounds, partial, infinite], options: .everything) { _ in example }
        #expect(out.map(\.windowID) == [1, 2, 3])
        #expect(out.map(\.layer) == [nil, 0, 0])
        #expect(out.map(\.bounds) == [nil, nil, nil])
    }

    @Test func skipsEntriesWithoutNumberOrPID() {
        let raw = [rawWindow(id: nil), rawWindow(pid: nil), rawWindow(id: 3)]
        let out = WindowList.parse(raw, options: .everything) { _ in example }
        #expect(out.map(\.windowID) == [3])
    }

    @Test func missingValuesGetPlaceholders() throws {
        let raw: RawWindow = [kCGWindowNumber as String: NSNumber(value: 1),
                              kCGWindowOwnerPID as String: NSNumber(value: 2)]
        let out = WindowList.parse([raw], options: .everything) { _ in nil }
        #expect(out == [WindowInfo(windowID: 1, pid: 2, bundleID: "<none>", appName: "<unknown>",
                                   title: "", width: 0, height: 0, onScreen: false)])
    }

    @Test func onlyCaptureTargetsUseTheLocalizedName() {
        let raw = [rawWindow(owner: nil)]
        #expect(WindowList.parse(raw, options: .everything) { _ in example }.first?.appName == "<unknown>")
        #expect(WindowList.parse(raw, options: .captureTargets) { _ in example }.first?.appName == "Localized")
        #expect(WindowList.parse(raw, options: .captureTargets) { _ in nil }.first?.appName == "<unknown>")
    }

    @Test func everythingKeepsSmallWindowsAndOrder() {
        let raw = [rawWindow(id: 1, width: 1, height: 1), rawWindow(id: 2), rawWindow(id: 3, width: 50, height: 50)]
        let out = WindowList.parse(raw, options: .everything) { _ in example }
        #expect(out.map(\.windowID) == [1, 2, 3])
    }

    @Test func captureTargetsDropSmallWindowsAndSortByArea() {
        let raw = [
            rawWindow(id: 1, width: 39, height: 500),
            rawWindow(id: 2, width: 500, height: 39.9),
            rawWindow(id: 3, width: 40, height: 40),
            rawWindow(id: 4, width: 800, height: 600),
            rawWindow(id: 5, width: 1000, height: 100),
        ]
        let out = WindowList.parse(raw, options: .captureTargets) { _ in example }
        #expect(out.map(\.windowID) == [4, 5, 3])
    }

    @Test func onlyCaptureTargetsExcludeDesktopElements() {
        #expect(WindowListOptions.captureTargets.excludesDesktopElements)
        #expect(!WindowListOptions.everything.excludesDesktopElements)
    }

    @Test func filtersByBundleIDAndAppName() {
        let all = [window(id: 1), window(id: 2, bundleID: "com.example.other"),
                   window(id: 3, appName: "Other")]
        func ids(_ bundleID: String?, _ appName: String?) -> [UInt32] {
            WindowList.filter(all, bundleID: bundleID, appName: appName).map(\.windowID)
        }
        #expect(ids(nil, nil) == [1, 2, 3])
        #expect(ids("com.example.app", nil) == [1, 3])
        #expect(ids("COM.EXAMPLE.APP", nil) == [])
        #expect(ids(nil, "eXaMpLe") == [1, 2])
        #expect(ids(nil, "Exam") == [])
        #expect(ids("com.example.app", "example") == [1])
    }
}
