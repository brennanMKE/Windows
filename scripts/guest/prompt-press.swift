// Press a button of a prompt in a test VM, for issue 0028. Research: nothing that ships
// may do this, so it is not part of the package and refuses to run outside a VM.
//
//   prompt-press look                     what is open: window, owner, texts, buttons
//   prompt-press press FILE BUTTON        press it if the only open prompt is still the one
//                                         that `look` wrote to FILE
//   prompt-press click FILE BUTTON        the same, with a mouse click at its place
//   prompt-press hold BUTTON GO           find the button now, and press it when the file
//                                         GO exists, whatever has changed until then
//   prompt-press click-at X Y             click there, whatever is there
//
// One line of JSON says what happened. Exit codes: 0 pressed, which does not mean that it
// had an effect, 3 something changed and nothing was pressed, 4 no such prompt or button,
// 5 macOS refused the press.

import AppKit

var inVM: Int32 = 0
var size = MemoryLayout<Int32>.size
guard sysctlbyname("kern.hv_vmm_present", &inVM, &size, nil, 0) == 0, inVM == 1 else {
    fputs("This answers prompts, so it runs only in a VM.\n", stderr)
    exit(2)
}
guard AXIsProcessTrusted() else {
    fputs("This process does not hold Accessibility.\n", stderr)
    exit(2)
}

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? T
}

func frame(_ element: AXUIElement) -> CGRect? {
    var position: CFTypeRef?, size: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
          AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
          let position, let size else { return nil }
    var rect = CGRect.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
          AXValueGetValue(size as! AXValue, .cgSize, &rect.size) else { return nil }
    return rect
}

func descendants(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 20 else { return [] }
    let children: [AXUIElement] = attribute(element, kAXChildrenAttribute) ?? []
    return children.flatMap { [$0] + descendants($0, depth: depth + 1) }
}

struct Prompt: Codable, Equatable {
    struct Button: Codable, Equatable {
        var title: String
        var x, y: Double
    }
    /// Never used twice by the window server while it runs.
    var window: Int
    var owner: Int32
    var texts: [String]
    var buttons: [Button]
}

let owners = [
    "com.apple.UserNotificationCenter", "com.apple.accessibility.universalAccessAuthWarn",
    "com.apple.SecurityAgent", "com.apple.coreservices.uiagent",
]

func open() -> [(prompt: Prompt, buttons: [AXUIElement])] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return owners.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:)).flatMap { app in
        let pid = app.processIdentifier
        let windows: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
        return windows.compactMap { window -> (Prompt, [AXUIElement])? in
            guard attribute(window, kAXRoleAttribute) == kAXWindowRole, let place = frame(window) else { return nil }
            // Accessibility gives no window ID, so the place has to tell.
            let numbers = list.filter {
                guard $0[kCGWindowOwnerPID as String] as? Int32 == pid,
                      let bounds = $0[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
                return abs(rect.minX - place.minX) < 1 && abs(rect.minY - place.minY) < 1
                    && abs(rect.width - place.width) < 1 && abs(rect.height - place.height) < 1
            }.compactMap { $0[kCGWindowNumber as String] as? Int }
            guard numbers.count == 1 else { return nil }
            var prompt = Prompt(window: numbers[0], owner: pid, texts: [], buttons: [])
            var buttons: [AXUIElement] = []
            for element in descendants(window) {
                switch attribute(element, kAXRoleAttribute) as String? {
                case kAXStaticTextRole: prompt.texts.append(attribute(element, kAXValueAttribute) ?? "")
                case kAXButtonRole:
                    guard let box = frame(element) else { continue }
                    prompt.buttons.append(.init(
                        title: (attribute(element, kAXTitleAttribute) ?? "").replacingOccurrences(of: "\u{2019}", with: "'"),
                        x: box.midX, y: box.midY))
                    buttons.append(element)
                default: break
                }
            }
            return (prompt, buttons)
        }
    }
}

func finish(_ result: String, _ code: Int32, _ more: [String: Any] = [:]) -> Never {
    let data = try! JSONSerialization.data(withJSONObject: more.merging(["result": result]) { $1 }, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
    exit(code)
}

func click(_ point: CGPoint) {
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(80_000)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let clock = ContinuousClock()
switch (arguments.first, arguments.count) {
case ("look", 1):
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    print(String(decoding: try encoder.encode(open().map(\.prompt)), as: UTF8.self))
case ("press", 3), ("click", 3):
    let expected = try JSONDecoder().decode([Prompt].self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
    let start = clock.now
    let now = open()
    guard expected.count == 1 else { finish("one prompt must be expected, not \(expected.count)", 4) }
    guard !now.isEmpty else { finish("no prompt can be read", 4) }
    guard now.map(\.prompt) == expected else { finish("changed, so nothing was pressed", 3) }
    guard let index = now[0].prompt.buttons.firstIndex(where: { $0.title == arguments[2] }) else {
        finish("no such button", 4)
    }
    let checked = clock.now
    var error = AXError.success
    if arguments[0] == "press" {
        error = AXUIElementPerformAction(now[0].buttons[index], kAXPressAction as CFString)
    } else {
        click(CGPoint(x: now[0].prompt.buttons[index].x, y: now[0].prompt.buttons[index].y))
    }
    // From the start of reading it again to the end of the press. In that time it can change.
    let times = ["checkMilliseconds": (checked - start) / .milliseconds(1),
                 "pressMilliseconds": (clock.now - checked) / .milliseconds(1)]
    error == .success ? finish("pressed", 0, times) : finish("AXError \(error.rawValue)", 5, times)
case ("hold", 3):
    guard let found = open().lazy.compactMap({ entry in
        entry.prompt.buttons.firstIndex { $0.title == arguments[1] }.map { entry.buttons[$0] }
    }).first else { finish("no such button", 4) }
    FileManager.default.createFile(atPath: arguments[2] + ".ready", contents: nil)
    while !FileManager.default.fileExists(atPath: arguments[2]) { usleep(50_000) }
    let error = AXUIElementPerformAction(found, kAXPressAction as CFString)
    error == .success ? finish("pressed", 0) : finish("AXError \(error.rawValue)", 5)
case ("click-at", 3):
    guard let x = Double(arguments[1]), let y = Double(arguments[2]) else { exit(64) }
    click(CGPoint(x: x, y: y))
    finish("clicked", 0)
default:
    fputs("Usage: prompt-press look | press FILE BUTTON | click FILE BUTTON | hold BUTTON GO | click-at X Y\n", stderr)
    exit(64)
}
