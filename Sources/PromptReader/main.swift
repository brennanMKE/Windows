// PromptReader: what Accessibility, a picture of the window and the log say about each
// open prompt, side by side. Research for issue 0027, for scripts/guest/reading.sh.
//
//   PromptReader FOLDER    writes FOLDER/WINDOW_ID.png and prints one JSON object
//
// It runs only in a VM, and install.sh leaves it out. It needs Accessibility and Screen
// Recording, which the image grants to the guest agent. It reads and presses nothing.
// The picture is of the prompt's own window, and the content of a password field is
// never asked for.

import ApplicationServices
import Foundation
import ImageIO
import PromptKit
import PromptLabKit
import PromptReading
import WindowKit

struct Report: Encodable {
    struct Entry: Encodable {
        struct Recognition: Encodable {
            var settings: TextRecognition.Settings
            var seconds: Double
            var lines: [RecognizedLine]
            var comparison: Comparison
        }

        var windowID: UInt32
        var kind: String
        var confidence: String
        var log: LogClaim
        var owner: String
        /// In points.
        var width, height: Double
        /// What Accessibility gives: how many windows the owner has, which of them is
        /// this one, and the error if it gives none.
        var accessibilityWindows: Int
        var accessibilityMatches: Int
        var accessibilityError: String?
        var elements: [WindowElement]
        /// Every role in the window and how often.
        var roles: [String: Int]
        /// In pixels. Nil if there is no picture.
        var pictureWidth, pictureHeight: Int?
        var pictureError: String?
        var recognitions: [Recognition]
    }

    var locked: Bool
    var trusted: Bool
    var prompts: [Entry]
}

func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value as? T
}

/// In points, from the top left corner of the screen.
func frame(_ element: AXUIElement) -> CGRect? {
    var position: CFTypeRef?, size: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
          AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
          let position, let size,
          CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var rect = CGRect.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
          AXValueGetValue(size as! AXValue, .cgSize, &rect.size) else { return nil }
    return rect
}

func descendants(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    // Behind a lock macOS gives the application as its own child without end.
    guard depth < 20 else { return [] }
    let children: [AXUIElement] = attribute(element, kAXChildrenAttribute) ?? []
    return children.flatMap { [$0] + descendants($0, depth: depth + 1) }
}

func describe(_ element: AXUIElement, in window: CGRect) -> WindowElement? {
    let role: WindowElement.Role
    var text = ""
    switch attribute(element, kAXRoleAttribute) as String? {
    case kAXStaticTextRole:
        role = .text
        text = attribute(element, kAXValueAttribute) ?? ""
    case kAXButtonRole, kAXPopUpButtonRole, kAXCheckBoxRole:
        role = .button
        text = attribute(element, kAXTitleAttribute) ?? ""
    case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole:
        if attribute(element, kAXSubroleAttribute) as String? == kAXSecureTextFieldSubrole {
            role = .secureField
        } else {
            role = .field
            text = attribute(element, kAXValueAttribute) ?? ""
        }
    default: return nil
    }
    let box = frame(element).map {
        Box(x: $0.minX - window.minX, y: $0.minY - window.minY, width: $0.width, height: $0.height)
    }
    return WindowElement(
        role, text, detail: attribute(element, kAXDescriptionAttribute),
        enabled: attribute(element, kAXEnabledAttribute), box: box)
}

func read(_ prompt: Prompt, window: WindowInfo, folder: URL) async -> Report.Entry {
    let bounds = window.bounds.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? .zero
    // As PromptProbe names it: what a person would say is asking.
    let claim = LogClaim(
        kind: prompt.kind.rawValue,
        program: prompt.responsible?.name ?? prompt.accessing?.name ?? prompt.accessing?.identifier,
        isCertain: prompt.confidence == .certain)
    var entry = Report.Entry(
        windowID: prompt.windowID, kind: prompt.kind.rawValue, confidence: prompt.confidence.rawValue, log: claim,
        owner: window.appName, width: bounds.width, height: bounds.height, accessibilityWindows: 0,
        accessibilityMatches: 0, elements: [], roles: [:], recognitions: [])

    let app = AXUIElementCreateApplication(prompt.ownerPID)
    AXUIElementSetMessagingTimeout(app, 5)
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
    if error != .success { entry.accessibilityError = "AXError \(error.rawValue)" }
    let all = value as? [AXUIElement] ?? []
    entry.accessibilityWindows = all.count
    let windows = all.filter { attribute($0, kAXRoleAttribute) == kAXWindowRole }
    if windows.count < all.count {
        entry.accessibilityError = "\(all.count - windows.count) of \(all.count) are no windows but "
            + (all.compactMap { attribute($0, kAXRoleAttribute) as String? }.first ?? "nothing")
    }
    // Public API has no window ID, so the place must match.
    let matches = windows.filter { frame($0).map { abs($0.minX - bounds.minX) < 1 && abs($0.minY - bounds.minY) < 1
        && abs($0.width - bounds.width) < 1 && abs($0.height - bounds.height) < 1 } ?? false }
    entry.accessibilityMatches = matches.count
    if matches.count == 1 {
        let inside = descendants(matches[0])
        for element in inside {
            entry.roles[attribute(element, kAXRoleAttribute) ?? "none", default: 0] += 1
        }
        entry.elements = inside.compactMap { describe($0, in: bounds) }
    }

    let path = folder.appending(path: "\(prompt.windowID).png")
    do {
        try WindowCapture.capture(windowID: prompt.windowID, to: path)
        guard let source = CGImageSourceCreateWithURL(path as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CaptureFailure("the picture cannot be read")
        }
        entry.pictureWidth = image.width
        entry.pictureHeight = image.height
        let clock = ContinuousClock()
        for (enlargement, corrects) in [(1, false), (2, false), (3, false), (1, true), (2, true)] {
            let settings = TextRecognition.Settings(enlargement: enlargement, correctsLanguage: corrects)
            let start = clock.now
            let lines = try await TextRecognition.lines(in: image, pointSize: bounds.size, settings: settings)
            entry.recognitions.append(.init(
                settings: settings, seconds: (clock.now - start) / .seconds(1), lines: lines,
                comparison: Comparison(elements: entry.elements, recognized: lines, log: claim)))
        }
    } catch {
        entry.pictureError = "\(error)"
    }
    return entry
}

do {
    _ = try VMPermit.check(flag: VMPermit.systemFlag())
} catch {
    FileHandle.standardError.write(Data("PromptReader runs only in a VM: \(error)\n".utf8))
    exit(77)
}
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: PromptReader FOLDER\n".utf8))
    exit(64)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
var detector = PromptDetector()
let prompts = try detector.check()
var report = Report(locked: detector.isLocked, trusted: AXIsProcessTrusted(), prompts: [])
let windows = WindowList.current(.everything) ?? []
for prompt in prompts {
    guard let window = windows.first(where: { $0.windowID == prompt.windowID }) else { continue }
    report.prompts.append(await read(prompt, window: window, folder: folder))
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
FileHandle.standardOutput.write(try encoder.encode(report) + Data("\n".utf8))
