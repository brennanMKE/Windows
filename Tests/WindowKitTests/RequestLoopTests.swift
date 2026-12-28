import Foundation
import Testing
@testable import WindowKit

@Suite struct RequestLoopTests {
    @Test func handlesOnlyRequestsInNameOrder() throws {
        try withTemporaryDirectory { dir in
            for name in ["b.json", "a.json", "c.response.json", "d.json.tmp", "e.response.json.tmp"] {
                try Data().write(to: dir.appendingPathComponent(name))
            }
            var handled: [String] = []
            var loop = RequestLoop(directory: dir, passesPerSweep: 600,
                                   handle: { handled.append($0.lastPathComponent) }, sweep: {})
            loop.pass()
            #expect(handled == ["a.json", "b.json"])
        }
    }

    @Test func sweepsOnceEveryFewPasses() throws {
        try withTemporaryDirectory { dir in
            var sweeps = 0
            var loop = RequestLoop(directory: dir, passesPerSweep: 3,
                                   handle: { _ in }, sweep: { sweeps += 1 })
            for _ in 0..<2 { loop.pass() }
            #expect(sweeps == 0)
            loop.pass()
            #expect(sweeps == 1)
            for _ in 0..<3 { loop.pass() }
            #expect(sweeps == 2)
        }
    }

    /// Without a pool in `pass`, both objects outlive it.
    @Test func releasesAutoreleasedObjectsAfterEachPass() throws {
        try withTemporaryDirectory { dir in
            try Data().write(to: dir.appendingPathComponent("a.json"))
            weak var fromHandle: NSObject?
            weak var fromSweep: NSObject?
            func autoreleased() -> NSObject {
                let object = NSObject()
                _ = Unmanaged.passRetained(object).autorelease()
                return object
            }
            var loop = RequestLoop(directory: dir, passesPerSweep: 1,
                                   handle: { _ in fromHandle = autoreleased(); #expect(fromHandle != nil) },
                                   sweep: { fromSweep = autoreleased(); #expect(fromSweep != nil) })
            loop.pass()
            #expect(fromHandle == nil)
            #expect(fromSweep == nil)
        }
    }
}
