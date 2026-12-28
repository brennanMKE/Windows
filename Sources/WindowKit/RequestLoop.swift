import Foundation

/// shotd's polling loop, one pass at a time.
public struct RequestLoop {
    private let directory: URL
    private let passesPerSweep: Int
    private let handle: (URL) -> Void
    private let sweep: () -> Void
    private var passesSinceSweep = 0

    public init(directory: URL, passesPerSweep: Int,
                handle: @escaping (URL) -> Void, sweep: @escaping () -> Void) {
        self.directory = directory
        self.passesPerSweep = passesPerSweep
        self.handle = handle
        self.sweep = sweep
    }

    /// Handles every waiting request in name order, then sweeps if it is time.
    ///
    /// The pool matters. shotd never returns to a run loop, so nothing else
    /// drains one, and even an idle pass leaves autoreleased objects behind.
    public mutating func pass() {
        autoreleasepool {
            if let items = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
                for name in items.sorted() where Self.isRequest(name) {
                    handle(directory.appendingPathComponent(name))
                }
            }
            passesSinceSweep += 1
            if passesSinceSweep >= passesPerSweep {
                sweep()
                passesSinceSweep = 0
            }
        }
    }

    static func isRequest(_ name: String) -> Bool {
        name.hasSuffix(".json") && !name.hasSuffix(".response.json")
    }
}
