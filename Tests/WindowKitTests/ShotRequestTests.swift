import Foundation
import Testing
@testable import WindowKit

@Suite struct ShotRequestTests {
    @Test(arguments: ["", "not json", "[1, 2]"])
    func refusesAnythingButAJSONObject(_ text: String) {
        #expect(throws: ShotRequestError.notJSON) { try request(text) }
    }

    @Test func decodesOperations() throws {
        #expect(try request(#"{"op":"list"}"#).operation() == .list)
        #expect(try request(#"{"op":"capture"}"#).operation() == .capture)
        #expect(try request("{}").operation() == .capture)
        #expect(throws: ShotRequestError.unknownOp("erase")) {
            try request(#"{"op":"erase"}"#).operation()
        }
    }

    @Test func decodesTargets() throws {
        #expect(try request(#"{"windowID":7}"#).target() == .window(7))
        #expect(try request(#"{"windowID":4294967295}"#).target() == .window(.max))
        #expect(try request(#"{"windowID":7,"bundleID":"com.example.app"}"#).target() == .window(7))
        #expect(try request(#"{"bundleID":"com.example.app"}"#).target()
            == .app(bundleID: "com.example.app", title: nil))
        #expect(try request(#"{"bundleID":"com.example.app","title":"Doc"}"#).target()
            == .app(bundleID: "com.example.app", title: "Doc"))
        #expect(throws: ShotRequestError.missingTarget) { try request(#"{"op":"capture"}"#).target() }
    }

    @Test(arguments: ["-1", "4294967296", "1e30", "7.5", #""7""#, "true", "null", "[7]"])
    func refusesAnInvalidWindowID(_ value: String) {
        #expect(throws: ShotRequestError.invalidWindowID) {
            try request(#"{"windowID":\#(value)}"#).target()
        }
        // It must not fall through to the bundle ID.
        #expect(throws: ShotRequestError.invalidWindowID) {
            try request(#"{"windowID":\#(value),"bundleID":"com.example.app"}"#).target()
        }
    }

    @Test(arguments: ["7", "7.5", "true", "null", #"["Doc"]"#, #"{"a":"Doc"}"#])
    func refusesATitleThatIsNotAString(_ value: String) {
        #expect(throws: ShotRequestError.invalidTitle) {
            try request(#"{"bundleID":"com.example.app","title":\#(value)}"#).target()
        }
    }

    @Test func aMissingOrEmptyTitleIsNoFilter() throws {
        let windows = [window(id: 1, title: "Main"), window(id: 2, title: "")]
        for json in [#"{"bundleID":"com.example.app"}"#, #"{"bundleID":"com.example.app","title":""}"#] {
            #expect(try request(json).target().matches(in: windows).map(\.windowID) == [1, 2])
        }
    }

    @Test func aWindowIDIgnoresTheTitle() throws {
        #expect(try request(#"{"windowID":7,"title":7}"#).target() == .window(7))
    }

    @Test func errorTextIsPartOfTheProtocol() {
        #expect("\(ShotRequestError.notJSON)" == "request is not valid JSON")
        #expect("\(ShotRequestError.unknownOp("erase"))" == "unknown op 'erase'; expected list or capture")
        #expect("\(ShotRequestError.missingTarget)" == "capture needs windowID or bundleID")
        #expect("\(ShotRequestError.invalidWindowID)"
            == "windowID is not valid; expected a whole number from 0 to 4294967295")
        #expect("\(ShotRequestError.invalidTitle)" == "title is not valid; expected a string")
    }
}

@Suite struct CaptureTargetTests {
    private let windows = [
        window(id: 1, title: "Main"),
        window(id: 2, title: "Second document"),
        window(id: 3, bundleID: "com.example.other", title: "Second document"),
    ]

    private func ids(_ target: CaptureTarget) -> [UInt32] {
        target.matches(in: windows).map(\.windowID)
    }

    @Test func matchesByWindowID() {
        #expect(ids(.window(2)) == [2])
        #expect(ids(.window(9)) == [])
    }

    @Test func matchesByBundleIDInTheGivenOrder() {
        #expect(ids(.app(bundleID: "com.example.app", title: nil)) == [1, 2])
        #expect(ids(.app(bundleID: "com.example.app", title: "")) == [1, 2])
        #expect(ids(.app(bundleID: "com.example.missing", title: nil)) == [])
    }

    @Test func narrowsByTitleIgnoringCase() {
        #expect(ids(.app(bundleID: "com.example.app", title: "SECOND")) == [2])
    }

    @Test func anUnmatchedTitleMatchesNothing() {
        #expect(ids(.app(bundleID: "com.example.app", title: "Third")) == [])
    }

    @Test func suggestsTheAppsWindowsWhenOnlyTheTitleIsWrong() {
        let target = CaptureTarget.app(bundleID: "com.example.app", title: "Third")
        #expect(target.suggestions(in: windows).map(\.windowID) == [1, 2])
    }

    @Test(arguments: [CaptureTarget.app(bundleID: "com.example.missing", title: nil),
                      .app(bundleID: "com.example.missing", title: "Main"), .window(9)])
    func suggestsEveryWindowWhenTheAppHasNone(_ target: CaptureTarget) {
        #expect(target.suggestions(in: windows).map(\.windowID) == [1, 2, 3])
    }
}

@Suite struct ShotResponseTests {
    /// The layer and bounds are for `windows --json` only.
    @Test func windowHasTheProtocolFields() throws {
        let target = window(id: 7, pid: 42, layer: 25,
                            bounds: WindowBounds(x: 1, y: 2, width: 800, height: 600))
        let data = try ShotResponse.data(["ok": true, "window": ShotResponse.fields(target)])
        #expect(String(decoding: data, as: UTF8.self) == """
            {
              "ok" : true,
              "window" : {
                "appName" : "Example",
                "bundleID" : "com.example.app",
                "height" : 600,
                "onScreen" : true,
                "pid" : 42,
                "title" : "Document",
                "width" : 800,
                "windowID" : 7
              }
            }
            """)
    }
}
