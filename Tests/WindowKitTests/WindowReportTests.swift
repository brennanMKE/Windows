import Foundation
import Testing
@testable import WindowKit

@Suite struct WindowReportTests {
    @Test func textIsAHeaderAndOneLinePerWindow() {
        #expect(WindowReport.text([]) == "WindowID\tPID\tBundleID\tAppName\tTitle")
        #expect(WindowReport.text([window(id: 7, pid: 42)])
            == "WindowID\tPID\tBundleID\tAppName\tTitle\n7\t42\tcom.example.app\tExample\tDocument")
    }

    @Test(arguments: ["\t", "\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"])
    func textReplacesATabOrLineBreakWithASpace(_ separator: String) {
        let messy = window(id: 7, pid: 42, bundleID: "com.example\(separator)app",
                           appName: "Exam\(separator)ple", title: "\(separator)Two\(separator)parts")
        #expect(WindowReport.text([messy])
            == "WindowID\tPID\tBundleID\tAppName\tTitle\n7\t42\tcom.example app\tExam ple\t Two parts")
    }

    @Test func textReplacesEachCharacterOfARun() {
        let line = WindowReport.text([window(id: 7, pid: 42, title: "a\r\nb\t\tc")]).split(separator: "\n").last
        #expect(line == "7\t42\tcom.example.app\tExample\ta  b  c")
    }

    @Test func textKeepsOtherCharacters() {
        let title = "Café — 日本語 👩‍👩‍👧 \"quoted\" a/b  c"
        #expect(WindowReport.text([window(title: title)]).hasSuffix("\tExample\t\(title)"))
    }

    @Test func jsonKeepsTabsAndLineBreaks() throws {
        let title = "a\tb\nc\r\nd\u{2028}e"
        let text = try WindowReport.json([window(title: title)])
        let array = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [NSDictionary])
        #expect(array.first?["title"] as? String == title)
    }

    @Test func jsonHasTheExpectedFields() throws {
        let text = try WindowReport.json([window(id: 7, pid: 42)])
        let array = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [NSDictionary])
        #expect(array == [["windowID": 7, "pid": 42, "bundleID": "com.example.app",
                           "appName": "Example", "title": "Document"]])
    }

    @Test func jsonReportsLayerAndBounds() throws {
        let text = try WindowReport.json([
            window(id: 7, pid: 42, layer: 25, bounds: WindowBounds(x: -1200, y: 25.5, width: 800, height: 600)),
        ])
        #expect(text == """
            [
              {
                "appName" : "Example",
                "bounds" : {
                  "height" : 600,
                  "width" : 800,
                  "x" : -1200,
                  "y" : 25.5
                },
                "bundleID" : "com.example.app",
                "layer" : 25,
                "pid" : 42,
                "title" : "Document",
                "windowID" : 7
              }
            ]
            """)
    }

    @Test func textDoesNotReportLayerOrBounds() {
        let bounds = WindowBounds(x: 1, y: 2, width: 800, height: 600)
        #expect(WindowReport.text([window(layer: 25, bounds: bounds)]) == WindowReport.text([window()]))
    }

    /// Another tool matches this text, so the spacing, the escaped slash and the
    /// key order are all part of the interface.
    @Test func jsonTextIsExact() throws {
        #expect(try WindowReport.json([window(id: 7, pid: 42, title: #"a/b "c" é"#)]) == #"""
            [
              {
                "appName" : "Example",
                "bundleID" : "com.example.app",
                "pid" : 42,
                "title" : "a\/b \"c\" é",
                "windowID" : 7
              }
            ]
            """#)
        #expect(try WindowReport.json([]) == "[\n\n]")
    }

    /// Another tool matches this text without parsing the JSON.
    @Test func jsonKeepsTheSpacingOtherToolsMatch() throws {
        let lines = try WindowReport.json([window()]).split(separator: "\n").map(String.init)
        #expect(lines.contains { $0.hasPrefix(#"    "appName" : "Example""#) })
        #expect(lines.contains { $0.hasPrefix(#"    "bundleID" : "com.example.app""#) })
    }
}
