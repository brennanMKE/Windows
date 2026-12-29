// Read or refuse the prompts that macOS shows, in a test VM.
//
//   prompt-ui read      print each prompt's text and buttons as JSON
//   prompt-ui dismiss   press the refusing button of each prompt
//   prompt-ui allow-screenshots
//                       accept the reminder that the first screenshot raises,
//                       which has no refusing button
//
// For the VM tests only, and not part of the package: nothing that ships may
// answer a prompt. It needs Accessibility, which the image grants to the guest
// agent. AppleScript would not do, because controlling System Events raises a
// prompt of its own.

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

func descendants(_ element: AXUIElement) -> [AXUIElement] {
    let children: [AXUIElement] = attribute(element, kAXChildrenAttribute) ?? []
    return children + children.flatMap(descendants)
}

struct Prompt {
    var texts: [String] = []
    var buttons: [(title: String, element: AXUIElement)] = []

    init(_ window: AXUIElement) {
        for element in descendants(window) {
            switch attribute(element, kAXRoleAttribute) as String? {
            case kAXStaticTextRole:
                if let text: String = attribute(element, kAXValueAttribute) { texts.append(text) }
            case kAXButtonRole:
                buttons.append((attribute(element, kAXTitleAttribute) ?? "", element))
            default: break
            }
        }
    }

    var refusal: AXUIElement? {
        // "Done" is Gatekeeper's, next to "Move to Trash". It leaves the app
        // where it is, unopened.
        let titles = ["don't allow", "deny", "cancel", "not now", "done"]
        return buttons.first {
            titles.contains($0.title.lowercased().replacingOccurrences(of: "\u{2019}", with: "'"))
        }?.element
    }
}

// The programs that draw them. The second one is for Accessibility only, the
// third for passwords (keychain items and administrator rights), and the last
// one for Gatekeeper.
let owners = [
    "com.apple.UserNotificationCenter", "com.apple.accessibility.universalAccessAuthWarn",
    "com.apple.SecurityAgent", "com.apple.coreservices.uiagent",
]
let prompts = owners
    .flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
    .flatMap { app -> [AXUIElement] in
        attribute(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) ?? []
    }
    // While the screen is locked, macOS gives the application itself instead of
    // each window, and it would be its own child without end.
    .filter { attribute($0, kAXRoleAttribute) == kAXWindowRole }
    .map(Prompt.init)
    // Gatekeeper's progress window asks nothing, and can stay behind the dialog.
    .filter { !($0.texts.first ?? "").hasPrefix("Verifying \u{201C}") }

switch CommandLine.arguments.dropFirst().first {
case "read":
    let report = prompts.map { ["texts": $0.texts, "buttons": $0.buttons.map(\.title)] }
    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: data, as: UTF8.self))
case "dismiss":
    for prompt in prompts {
        guard let button = prompt.refusal,
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            fputs("Could not refuse: \(prompt.texts) \(prompt.buttons.map(\.title))\n", stderr)
            exit(1)
        }
    }
case "allow-screenshots":
    for prompt in prompts where prompt.texts.contains(where: { $0.contains("private window picker") }) {
        guard let button = prompt.buttons.first(where: { $0.title == "Allow" })?.element,
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            fputs("Could not accept: \(prompt.texts)\n", stderr)
            exit(1)
        }
    }
default:
    fputs("Usage: prompt-ui read|dismiss|allow-screenshots\n", stderr)
    exit(64)
}
