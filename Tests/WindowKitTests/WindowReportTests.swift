import Foundation
import Testing
@testable import WindowKit

@Suite struct WindowReportTests {
    @Test func textIsAHeaderAndOneLinePerWindow() {
        #expect(WindowReport.text([]) == "WindowID\tPID\tBundleID\tAppName\tTitle")
        #expect(WindowReport.text([window(id: 7, pid: 42)])
            == "WindowID\tPID\tBundleID\tAppName\tTitle\n7\t42\tcom.example.app\tExample\tDocument")
    }

    @Test func jsonHasTheExpectedFields() throws {
        let text = try WindowReport.json([window(id: 7, pid: 42)])
        let array = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [NSDictionary])
        #expect(array == [["windowID": 7, "pid": 42, "bundleID": "com.example.app",
                           "appName": "Example", "title": "Document"]])
    }

    /// Another tool matches this text without parsing the JSON.
    @Test func jsonKeepsTheSpacingOtherToolsMatch() throws {
        let lines = try WindowReport.json([window()]).split(separator: "\n").map(String.init)
        #expect(lines.contains { $0.hasPrefix(#"    "appName" : "Example""#) })
        #expect(lines.contains { $0.hasPrefix(#"    "bundleID" : "com.example.app""#) })
    }
}
