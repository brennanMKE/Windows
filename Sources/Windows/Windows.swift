import Foundation
import ArgumentParser
import WindowKit

@main
struct Windows: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List macOS windows with their process IDs and bundle identifiers",
        version: "1.1.1"
    )

    @Flag(name: .shortAndLong, help: "Output as JSON")
    var json: Bool = false

    @Option(name: .shortAndLong, help: "Only list windows owned by this bundle identifier")
    var bundleID: String?

    @Option(name: .shortAndLong, help: "Only list windows owned by this app name (case-insensitive)")
    var appName: String?

    mutating func run() throws {
        guard let all = WindowList.current(.everything) else {
            fputs("Error: Failed to get window list\n", stderr)
            throw ExitCode.failure
        }
        let windows = WindowList.filter(all, bundleID: bundleID, appName: appName)

        if json {
            // An error thrown here is printed to stderr, and the exit code is 1.
            print(try WindowReport.json(windows))
        } else {
            print(WindowReport.text(windows))
        }
    }
}
