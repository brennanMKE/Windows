import CoreGraphics
import Foundation
import Vision

/// Vision's text recognition on one picture. It asks for no permission: taking the
/// picture is what needs one.
public enum TextRecognition {
    public struct Settings: Codable, Equatable, Sendable {
        /// The picture is made this many times larger first.
        public var enlargement: Int
        /// Vision then prefers known words, which can change a name.
        public var correctsLanguage: Bool

        public init(enlargement: Int = 1, correctsLanguage: Bool = false) {
            self.enlargement = enlargement
            self.correctsLanguage = correctsLanguage
        }
    }

    public struct Failure: Error, CustomStringConvertible {
        public var description: String
    }

    /// Every line that Vision reports, those of low confidence too. `pointSize` is the
    /// size of the window that the picture shows, for the places of the lines.
    public static func lines(in image: CGImage, pointSize: CGSize, settings: Settings) async throws -> [RecognizedLine] {
        var request = RecognizeTextRequest(.revision3)
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = settings.correctsLanguage
        request.automaticallyDetectsLanguage = false
        request.recognitionLanguages = [Locale.Language(identifier: "en-US")]
        // Vision's default may leave out small text in a tall window. 0 is no limit.
        request.minimumTextHeightFraction = 0
        let picture = try enlarged(image, times: settings.enlargement)
        return try await request.perform(on: picture).compactMap { observation in
            guard let best = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox.toImageCoordinates(pointSize, origin: .upperLeft)
            return RecognizedLine(
                best.string, confidence: Double(best.confidence),
                box: Box(x: box.minX, y: box.minY, width: box.width, height: box.height))
        }
    }

    /// On white, because the edges of a window are transparent.
    static func enlarged(_ image: CGImage, times: Int) throws -> CGImage {
        let width = image.width * times, height = image.height * times
        guard times > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(description: "cannot draw a picture of \(width) x \(height)")
        }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(all)
        context.interpolationQuality = .high
        context.draw(image, in: all)
        guard let result = context.makeImage() else { throw Failure(description: "cannot make a picture") }
        return result
    }
}
