// shotd — a screenshot agent that runs inside the user's Aqua session.
//
// WHY THIS EXISTS: screencapture cannot work over SSH. An SSH session has no
// window server connection, and more importantly macOS attributes the attempt
// to the SSH ancestry, which holds no Screen Recording grant and cannot be
// prompted headlessly. `sudo launchctl asuser <uid> screencapture` fails too --
// entering the session is not enough, because the grant is the blocker.
//
// So: a LaunchAgent with LimitLoadToSessionType=Aqua. launchd starts it inside
// the GUI session, it becomes its own responsible process, and Screen Recording
// is granted to THIS BINARY once, by hand, at the machine.
//
// WHY A COMPILED BINARY AND NOT A SCRIPT: a TCC grant attaches to the
// executable, which for a script is the interpreter. Granting Screen Recording
// to /usr/bin/python3 or /bin/bash would let anything on the host capture the
// screen. Homelab/docs/joe-full-disk-access.md already makes this argument for
// Full Disk Access; this is the same trade, decided the same way.
//
// PROTOCOL (deliberately files, not a port -- no listener, no auth to get
// wrong, and requests serialize naturally):
//
//   request   ~/.shotd/requests/<id>.json      {"op":"list"}
//                                              {"op":"capture","bundleID":"..."}
//   response  ~/.shotd/requests/<id>.response.json
//   images    ~/.shotd/shots/<id>.png
//
// Both sides write to a .tmp path and rename, so neither can ever read a
// half-written file.

import Foundation
import WindowKit

let home = FileManager.default.homeDirectoryForCurrentUser
let root = home.appendingPathComponent(".shotd")
let requestsDir = root.appendingPathComponent("requests")
let shotsDir = root.appendingPathComponent("shots")

// Images are evidence, not archives. Anything older than this is swept on each
// pass so a long-running agent cannot fill the boot disk.
let shotRetention: TimeInterval = 24 * 60 * 60

func log(_ message: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write("\(stamp) shotd: \(message)\n".data(using: .utf8)!)
}

// `caffeinate -u` asserts USER activity, which is what dismisses the shield --
// it is not merely a sleep inhibitor like a bare `caffeinate`. This works only
// because these machines do not require a password on wake; where one is
// required, nothing a daemon can do will clear the lock, and saying so plainly
// is the whole point of the return value.
func wakeScreen() -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
    p.arguments = ["-u", "-t", "2"]
    do { try p.run() } catch {
        log("could not run caffeinate: \(error)")
        return false
    }
    // Poll rather than sleep a fixed amount: the unlock took well under a
    // second on an M1, but the shield is torn down asynchronously and a fixed
    // wait is either too short on a busy machine or wasted on an idle one.
    for _ in 0..<40 {
        Thread.sleep(forTimeInterval: 0.25)
        if !ScreenLock.isLockedNow() {
            // Let the Window Server finish re-compositing before anything is
            // listed or imaged, or the capture catches a half-drawn window.
            Thread.sleep(forTimeInterval: 0.5)
            return true
        }
    }
    return false
}

func listWindows() -> [WindowInfo] {
    WindowList.current(.captureTargets) ?? []
}

func respond(_ id: String, _ payload: [String: Any]) {
    let target = requestsDir.appendingPathComponent("\(id).response.json")
    let tmp = requestsDir.appendingPathComponent("\(id).response.json.tmp")
    do {
        let data = try ShotResponse.data(payload)
        try data.write(to: tmp)
        _ = try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: tmp, to: target)
    } catch {
        log("could not write response for \(id): \(error)")
    }
}

func handle(_ requestURL: URL) {
    let id = requestURL.deletingPathExtension().lastPathComponent
    defer { try? FileManager.default.removeItem(at: requestURL) }

    guard let data = try? Data(contentsOf: requestURL),
          let request = try? ShotRequest(data: data) else {
        respond(id, ["ok": false, "error": "\(ShotRequestError.notJSON)"])
        return
    }

    // Wake BEFORE listing. A list taken through the shield contains nothing but
    // the shield, so every decision made from it -- which window matches, which
    // is largest -- is made on the wrong data.
    var wokeScreen = false
    if ScreenLock.isLockedNow() {
        wokeScreen = wakeScreen()
        log("screen was locked; wake \(wokeScreen ? "succeeded" : "FAILED")")
        if !wokeScreen {
            respond(id, ["ok": false,
                         "error": "screen is locked and waking it did not clear the lock; "
                                + "it needs unlocking at the machine, or Lock Screen is "
                                + "set to require a password",
                         "screenLocked": true])
            return
        }
    }

    let windows = listWindows()

    let candidates: [WindowInfo]
    do {
        switch try request.operation() {
        case .list:
            respond(id, ["ok": true, "op": "list", "windows": windows.map(ShotResponse.fields),
                         "wokeScreen": wokeScreen])
            log("list -> \(windows.count) windows")
            return
        case .capture:
            candidates = try request.target().matches(in: windows)
        }
    } catch {
        respond(id, ["ok": false, "error": "\(error)"])
        return
    }

    guard let target = candidates.first else {
        // Hand back what IS on screen. A failed match is nearly always a
        // bundle ID typo or an app that is not running, and the list is the
        // answer to both.
        respond(id, ["ok": false,
                     "error": "no matching window on screen",
                     "windows": windows.map(ShotResponse.fields)])
        log("capture -> no match for \(request.fields)")
        return
    }

    let out = shotsDir.appendingPathComponent("\(id).png")
    do {
        try WindowCapture.capture(windowID: target.windowID, to: out)
        let attrs = try? FileManager.default.attributesOfItem(atPath: out.path)
        let bytes = (attrs?[.size] as? Int) ?? 0
        respond(id, ["ok": true, "op": "capture", "path": out.path,
                     "bytes": bytes, "window": ShotResponse.fields(target),
                     "matched": candidates.count, "wokeScreen": wokeScreen])
        log("capture -> \(target.bundleID) window \(target.windowID) -> \(out.lastPathComponent)")
    } catch {
        respond(id, ["ok": false, "error": "\(error)", "window": ShotResponse.fields(target)])
        log("capture failed: \(error)")
    }
}

func sweepOldShots() {
    FileSweep.removeItems(in: shotsDir, modifiedBefore: Date().addingTimeInterval(-shotRetention))
}

// --- main ---

for dir in [requestsDir, shotsDir] {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
}

if CommandLine.arguments.contains("--selftest") {
    // Proves the grant without needing a request round trip. Run this straight
    // after granting Screen Recording, from the console on this machine.
    if ScreenLock.isLockedNow() {
        print("screen is locked; waking it first")
        if !wakeScreen() { print("FAILED: could not clear the lock"); exit(1) }
    }
    let ws = listWindows()
    print("windows on screen: \(ws.count)")
    guard let first = ws.first else { print("no windows to capture"); exit(1) }
    let out = shotsDir.appendingPathComponent("selftest.png")
    do {
        try WindowCapture.capture(windowID: first.windowID, to: out)
        print("captured \(first.bundleID) -> \(out.path)")
        exit(0)
    } catch {
        print("FAILED: \(error)")
        print("If this says 'could not create image', Screen Recording is not")
        print("granted to this binary. System Settings > Privacy & Security >")
        print("Screen & System Audio Recording.")
        exit(1)
    }
}

log("started; watching \(requestsDir.path)")
var sweepCounter = 0
while true {
    if let items = try? FileManager.default.contentsOfDirectory(atPath: requestsDir.path) {
        for name in items.sorted() where name.hasSuffix(".json") && !name.hasSuffix(".response.json") {
            handle(requestsDir.appendingPathComponent(name))
        }
    }
    sweepCounter += 1
    if sweepCounter >= 600 { sweepOldShots(); sweepCounter = 0 }  // ~every 5 min
    Thread.sleep(forTimeInterval: 0.5)
}
