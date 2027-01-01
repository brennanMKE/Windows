// Pictures of a test VM's screen with ScreenCaptureKit, for scripts/guest/picturing.sh.
// It stands in for Belfry's helper (issue 0039) until that exists.
//
//   screen-picture list                      the displays, as two APIs of macOS give them
//   screen-picture display WIDTH HEIGHT PNG  the main display, reduced to fit, never enlarged
//   screen-picture window ID PNG             one window, whether or not it can be seen
//   screen-picture series COUNT SECONDS WIDTH HEIGHT
//                                            that many pictures in one process, as JPEG in
//                                            memory, with the cost of each
//   screen-picture encode PNG jpeg|heic QUALITY|max:BYTES FILE
//                                            with max: the best quality that fits
//   screen-picture read PNG [X Y WIDTH HEIGHT]
//                                            the lines of text in it, or in that part, which
//                                            is given as shares of the picture from 0 to 1
//   screen-picture words PNG                 the same for a large picture full of small text,
//                                            in parts that overlap and are made larger first
//   screen-picture sample JSON SHARE         fill that share of the screen's width and height
//                                            with made-up words in four sizes, write them to
//                                            JSON, and wait
//
// Each prints one JSON object. A capture that fails says why in "error", and exits with 1.
// It never asks for a permission, but macOS may ask by itself when it tries.
//
// For the VM tests only, and not part of the package. It refuses to run outside a VM.

import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

var inVM: Int32 = 0
var size = MemoryLayout<Int32>.size
guard sysctlbyname("kern.hv_vmm_present", &inVM, &size, nil, 0) == 0, inVM == 1 else {
    fputs("This takes pictures of the screen, so it runs only in a VM.\n", stderr)
    exit(2)
}

struct Failure: Error, CustomStringConvertible { var description: String }

func finish(_ report: [String: Any], code: Int32 = 0) -> Never {
    let data = try! JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .withoutEscapingSlashes])
    FileHandle.standardOutput.write(data + Data("\n".utf8))
    exit(code)
}

/// What this process has used: processor time in seconds, and the most memory in bytes.
func usage() -> (processor: Double, memory: Int) {
    var used = rusage()
    getrusage(RUSAGE_SELF, &used)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
    return (seconds(used.ru_utime) + seconds(used.ru_stime), used.ru_maxrss)
}

func fitted(_ width: Int, _ height: Int, into box: (Int, Int)) -> (Int, Int) {
    let scale = min(1, Double(box.0) / Double(width), Double(box.1) / Double(height))
    return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
}

func pixels(of display: CGDirectDisplayID) -> (Int, Int) {
    guard let mode = CGDisplayCopyDisplayMode(display) else { return (CGDisplayPixelsWide(display), CGDisplayPixelsHigh(display)) }
    return (mode.pixelWidth, mode.pixelHeight)
}

func displayPicture(box: (Int, Int)) async throws -> CGImage {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
        throw Failure(description: "no display")
    }
    let settings = SCStreamConfiguration()
    let all = pixels(of: display.displayID)
    (settings.width, settings.height) = fitted(all.0, all.1, into: box)
    settings.showsCursor = false
    return try await SCScreenshotManager.captureImage(
        contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: settings)
}

func windowPicture(_ id: CGWindowID) async throws -> CGImage {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    guard let window = content.windows.first(where: { $0.windowID == id }) else {
        throw Failure(description: "window \(id) is not among the \(content.windows.count) that ScreenCaptureKit lists")
    }
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let settings = SCStreamConfiguration()
    settings.width = max(1, Int(filter.contentRect.width * CGFloat(filter.pointPixelScale)))
    settings.height = max(1, Int(filter.contentRect.height * CGFloat(filter.pointPixelScale)))
    settings.showsCursor = false
    return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
}

/// Brightness from 0 to 255, on average, and how much it varies. 0 and 0 is black.
func brightness(_ image: CGImage) -> (mean: Double, deviation: Double) {
    let width = 200, height = 150
    var gray = [UInt8](repeating: 0, count: width * height)
    gray.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    let mean = gray.reduce(0) { $0 + Double($1) } / Double(gray.count)
    let variance = gray.reduce(0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / Double(gray.count)
    return ((mean * 10).rounded() / 10, (variance.squareRoot() * 10).rounded() / 10)
}

func encoded(_ image: CGImage, _ type: UTType, quality: Double = 1) throws -> Data {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
        throw Failure(description: "no encoder for \(type.identifier)")
    }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw Failure(description: "could not encode") }
    return data as Data
}

func picture(at path: String) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure(description: "cannot read \(path)") }
    return image
}

func lines(in image: CGImage) async throws -> [String] {
    var request = RecognizeTextRequest(.revision3)
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.automaticallyDetectsLanguage = false
    request.recognitionLanguages = [Locale.Language(identifier: "en-US")]
    request.minimumTextHeightFraction = 0
    return try await request.perform(on: image).compactMap { $0.topCandidates(1).first?.string }
}

/// Vision finds next to nothing in a whole picture of 3200 x 2000 that is full of text.
func smallLines(in image: CGImage) async throws -> [String] {
    var all: [String] = []
    let width = image.width / 4, height = image.height / 4
    for column in 0..<4 {
        for row in 0..<4 {
            let part = CGRect(x: column * width, y: row * height, width: width, height: height)
                .insetBy(dx: -Double(width) / 8, dy: -Double(height) / 16)
                .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
            let times = image.width > 2000 ? 2 : 4
            guard let cut = image.cropping(to: part),
                  let context = CGContext(data: nil, width: cut.width * times, height: cut.height * times, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            context.interpolationQuality = .high
            context.draw(cut, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            if let larger = context.makeImage() { all += try await lines(in: larger) }
        }
    }
    return all
}

/// A picture, saved, and what it cost.
func take(to path: String, _ capture: () async throws -> CGImage) async -> Never {
    // A capture without an answer is an answer too.
    DispatchQueue.global().asyncAfter(deadline: .now() + 20) { finish(["error": "no answer in 20 s"], code: 1) }
    let clock = ContinuousClock(), start = clock.now
    let allowed = CGPreflightScreenCaptureAccess()
    do {
        let image = try await capture()
        let seconds = (clock.now - start) / .seconds(1)
        let light = brightness(image)
        try encoded(image, .png).write(to: URL(fileURLWithPath: path))
        finish(["preflight": allowed, "seconds": seconds, "width": image.width, "height": image.height,
                "mean": light.mean, "deviation": light.deviation])
    } catch {
        let error = error as NSError
        finish(["preflight": allowed, "error": error is Failure ? "\(error as Error)" : "\(error.domain) \(error.code): \(error.localizedDescription)"], code: 1)
    }
}

/// Words that nobody wrote, each one only once.
func madeUpWords(_ count: Int, seed: UInt64) -> [String] {
    var state = seed
    func next(_ limit: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(limit))
    }
    let starts = ["b", "d", "f", "g", "k", "m", "n", "p", "r", "s", "t", "v"], vowels = ["a", "e", "o", "u"]
    var seen = Set<String>(), words: [String] = []
    while words.count < count {
        let word = (0..<3).map { _ in starts[next(starts.count)] + vowels[next(vowels.count)] }.joined()
        if seen.insert(word).inserted { words.append(word) }
    }
    return words
}

@MainActor func showSample(writing path: String, share: Double) throws -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    guard let screen = NSScreen.main else { throw Failure(description: "no screen") }
    let size = CGSize(width: screen.visibleFrame.width * share, height: screen.visibleFrame.height * share)
    let window = NSWindow(contentRect: CGRect(origin: screen.visibleFrame.origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
    let content = NSView(frame: CGRect(origin: .zero, size: size))
    var expected: [String: [String]] = [:]
    for (index, points) in [11, 13, 22, 26].enumerated() {
        let half = CGSize(width: content.frame.width / 2, height: content.frame.height / 2)
        let view = NSTextField(wrappingLabelWithString: "")
        view.frame = CGRect(x: CGFloat(index % 2) * half.width, y: CGFloat(index / 2) * half.height, width: half.width, height: half.height)
        let font = NSFont.monospacedSystemFont(ofSize: CGFloat(points), weight: .regular)
        let columns = Int((half.width - 20) / font.maximumAdvancement.width) / 7 - 1
        let rows = Int(half.height / (font.ascender - font.descender + font.leading + 2)) - 2
        let words = madeUpWords(min(columns * rows, 1500), seed: UInt64(points))
        view.stringValue = stride(from: 0, to: words.count, by: columns)
            .map { words[$0..<min($0 + columns, words.count)].joined(separator: " ") }.joined(separator: "\n")
        view.font = font
        view.drawsBackground = true
        // Two as a dark terminal, two as a document.
        view.backgroundColor = index % 3 == 0 ? NSColor(white: 0.12, alpha: 1) : .white
        view.textColor = index % 3 == 0 ? NSColor(white: 0.9, alpha: 1) : .black
        content.addSubview(view)
        expected["\(points)"] = words
    }
    window.contentView = content
    window.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        let report: [String: Any] = ["words": expected, "scale": screen.backingScaleFactor]
        try! JSONSerialization.data(withJSONObject: report).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
    app.run()
    exit(0)
}

_ = CGMainDisplayID() // connects to the window server, which ScreenCaptureKit expects
let arguments = Array(CommandLine.arguments.dropFirst())
let numbers = arguments.dropFirst().compactMap(Double.init)
do {
    switch (arguments.first, arguments.count) {
    case ("list", 1):
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { finish(["error": "no answer in 20 s"], code: 1) }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &count)
        let online: [[String: Any]] = ids.prefix(Int(count)).map {
            let all = pixels(of: $0)
            return ["id": $0, "active": CGDisplayIsActive($0) != 0, "asleep": CGDisplayIsAsleep($0) != 0, "pixels": "\(all.0)x\(all.1)"]
        }
        var report: [String: Any] = ["online": online, "preflight": CGPreflightScreenCaptureAccess()]
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            report["shareable"] = content.displays.map { ["id": Int($0.displayID), "points": "\($0.width)x\($0.height)"] as [String: Any] }
        } catch {
            report["error"] = "\((error as NSError).domain) \((error as NSError).code): \(error.localizedDescription)"
        }
        finish(report)
    case ("display", 4) where numbers.count == 2:
        await take(to: arguments[3]) { try await displayPicture(box: (Int(numbers[0]), Int(numbers[1]))) }
    case ("window", 3) where numbers.count == 1:
        await take(to: arguments[2]) { try await windowPicture(CGWindowID(numbers[0])) }
    case ("series", 5) where numbers.count == 4:
        let clock = ContinuousClock(), before = usage()
        var each: [[String: Any]] = []
        for index in 0..<Int(numbers[0]) {
            if index > 0 { try await Task.sleep(for: .seconds(numbers[1])) }
            let start = clock.now, used = usage().processor
            let image = try await displayPicture(box: (Int(numbers[2]), Int(numbers[3])))
            let captured = clock.now
            let data = try encoded(image, .jpeg, quality: 0.6)
            each.append(["capture": (captured - start) / .seconds(1), "encode": (clock.now - captured) / .seconds(1),
                         "processor": usage().processor - used, "bytes": data.count, "pixels": "\(image.width)x\(image.height)"])
        }
        finish(["pictures": each, "processorBefore": before.processor, "processor": usage().processor, "memory": usage().memory])
    case ("encode", 5):
        let image = try picture(at: arguments[1])
        let type: UTType = arguments[2] == "heic" ? .heic : .jpeg
        var quality = Double(arguments[3]) ?? 1, data = try encoded(image, type, quality: quality)
        if arguments[3].hasPrefix("max:"), let limit = Int(arguments[3].dropFirst(4)) {
            var low = 0.0, high = 1.0
            for _ in 0..<7 {
                let middle = (low + high) / 2
                if try encoded(image, type, quality: middle).count <= limit { low = middle } else { high = middle }
            }
            quality = low
            data = try encoded(image, type, quality: low)
        }
        try data.write(to: URL(fileURLWithPath: arguments[4]))
        finish(["format": arguments[2], "quality": quality, "bytes": data.count, "width": image.width, "height": image.height])
    case ("read", 2),
         ("read", 6) where numbers.count == 4:
        var image = try picture(at: arguments[1])
        if numbers.count == 4 {
            let width = Double(image.width), height = Double(image.height)
            let part = CGRect(x: numbers[0] * width, y: numbers[1] * height, width: numbers[2] * width, height: numbers[3] * height)
            guard let cut = image.cropping(to: part.integral) else { throw Failure(description: "that part is not in the picture") }
            image = cut
        }
        finish(["lines": try await lines(in: image)])
    case ("words", 2): finish(["lines": try await smallLines(in: try picture(at: arguments[1]))])
    case ("sample", 3) where numbers.count == 1: try showSample(writing: arguments[1], share: numbers[0])
    default:
        fputs("Usage: screen-picture list | display WIDTH HEIGHT PNG | window ID PNG | series COUNT SECONDS WIDTH HEIGHT"
            + " | encode PNG FORMAT QUALITY FILE | read PNG [X Y WIDTH HEIGHT] | words PNG | sample JSON SHARE\n", stderr)
        exit(64)
    }
} catch {
    finish(["error": "\(error)"], code: 1)
}
