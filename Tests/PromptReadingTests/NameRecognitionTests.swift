import AppKit
import Testing
@testable import PromptReading

/// How text recognition reads names that are easy to confuse, drawn as a prompt draws its
/// title. Run with PROMPT_READING_NAMES=1: what Vision reads depends on the version of
/// macOS, so this prints a table for issue 0027 and expects nothing of it.
@Suite struct NameRecognitionTests {
    static let names = [
        "Terminal", "TerminaI", "Termina1", "PayPal", "PayPaI", "Modern", "Modem", "Zoom", "Z00m",
        "S\u{430}fari", "\u{421}hrome", "Prompt\u{200B}Lab", "com.example.a-b_c", "MyApp 2", "MyApp  2", "iTerm2",
    ]

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROMPT_READING_NAMES"] != nil))
    func table() async throws {
        for scale in [1, 2] {
            for corrects in [false, true] {
                for name in Self.names {
                    let sentence = "\u{201C}\(name)\u{201D} would like to access the Camera."
                    let image = try #require(Self.draw(sentence, scale: scale))
                    let lines = try await TextRecognition.lines(
                        in: image, pointSize: CGSize(width: 260, height: 60),
                        settings: .init(enlargement: 2, correctsLanguage: corrects))
                    let text = Comparison.inReadingOrder(lines).map(\.text).joined(separator: " ")
                    let isRight = PlainText.of(text) == PlainText.of(sentence)
                    print("NAME \(scale)x corrected=\(corrects) \(isRight ? "same  " : "DIFFERS") "
                        + "\(name.debugDescription) -> \(text) \(lines.map(\.confidence).min() ?? 0)"
                        + " hidden=\(PlainText.hidesCharacters(name)) mixed=\(PlainText.mixesAlphabets(name))")
                }
            }
        }
    }

    static func draw(_ text: String, scale: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: 260 * scale, height: 60 * scale, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 260 * scale, height: 60 * scale))
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(string: text, attributes: [
            .font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.black,
        ]).draw(in: CGRect(x: 16, y: 8, width: 228, height: 44))
        return context.makeImage()
    }
}
