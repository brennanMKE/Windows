import Testing
@testable import PromptReading

@Suite struct ComparisonTests {
    static let title = "\u{201C}PromptLab\u{201D} would like to access the Camera."
    static let titleBox = Box(x: 20, y: 80, width: 220, height: 32)
    static let elements = [
        WindowElement(.text, title, box: titleBox),
        WindowElement(.button, "Don\u{2019}t Allow", box: Box(x: 20, y: 160, width: 100, height: 28)),
        WindowElement(.button, "Allow", box: Box(x: 140, y: 160, width: 100, height: 28)),
    ]
    static let lines = [
        RecognizedLine("Allow", box: Box(x: 170, y: 167, width: 40, height: 14)),
        RecognizedLine("Don't Allow", box: Box(x: 35, y: 167, width: 70, height: 14)),
        RecognizedLine("access the Camera.", box: Box(x: 60, y: 97, width: 130, height: 14)),
        RecognizedLine("\"PromptLab\" would like to", box: Box(x: 40, y: 81, width: 180, height: 14)),
    ]
    static let log = LogClaim(kind: "camera", program: "PromptLab", isCertain: true)

    private func reasons(_ elements: [WindowElement] = elements, _ lines: [RecognizedLine] = lines,
                         _ log: LogClaim? = log) -> [Comparison.Reason] {
        Comparison(elements: elements, recognized: lines, log: log).reasons
    }

    private func replacing(_ index: Int, with text: String) -> [WindowElement] {
        var elements = Self.elements
        elements[index].text = text
        return elements
    }

    @Test func threeSourcesThatAgree() {
        let comparison = Comparison(elements: Self.elements, recognized: Self.lines, log: Self.log)
        #expect(comparison.agrees)
        #expect(comparison.elements[0].recognized == "\"PromptLab\" would like to access the Camera.")
        #expect(comparison.elements.map(\.errors) == [0, 0, 0])
    }

    @Test func aMisreadLetterIsADifference() {
        var lines = Self.lines
        lines[3].text = "\"PromptLah\" would like to"
        #expect(reasons(Self.elements, lines) == [.textDiffers])
    }

    @Test func textInOnlyOneSourceIsADifference() {
        #expect(reasons(Self.elements, Array(Self.lines.dropFirst())) == [.textNotInPicture])
        #expect(reasons(Array(Self.elements.dropLast())) == [.textOnlyInPicture])
        #expect(reasons(Self.elements, []) == [.nothingRecognized, .textNotInPicture])
    }

    @Test func nothingFromAccessibilityIsNoAgreement() {
        #expect(reasons([]) == [.accessibilityIncomplete, .textOnlyInPicture, .otherProgram, .otherKind])
    }

    @Test func placesAreNeeded() {
        var elements = Self.elements
        elements[2].box = nil
        #expect(reasons(elements).contains(.placesUnknown))
    }

    @Test func lowConfidenceIsAReason() {
        var lines = Self.lines
        lines[0].confidence = 0.3
        #expect(reasons(Self.elements, lines) == [.lowConfidence])
    }

    @Test func theLogMustNameTheSame() {
        #expect(reasons(Self.elements, Self.lines, nil) == [.notInLog])
        #expect(reasons(Self.elements, Self.lines, .init(kind: "camera", program: "PromptLab", isCertain: false)) == [.notInLog])
        #expect(reasons(Self.elements, Self.lines, .init(kind: "camera", program: nil, isCertain: true)) == [.programUnknown])
        #expect(reasons(Self.elements, Self.lines, .init(kind: "camera", program: "Other", isCertain: true)) == [.otherProgram])
        #expect(reasons(Self.elements, Self.lines, .init(kind: "microphone", program: "PromptLab", isCertain: true)) == [.otherKind])
        #expect(reasons(Self.elements, Self.lines, .init(kind: "privacy", program: "PromptLab", isCertain: true)) == [.kindNotChecked])
    }

    /// An app writes the explanation in its prompt, so a name in there proves nothing.
    @Test func aNameInTheExplanationDoesNotCount() {
        #expect(!Comparison.names("Safari", in: "This is for \"Safari\" and wants to help."))
        #expect(Comparison.names("Safari", in: "\"Safari\" would like to access the Camera."))
        #expect(Comparison.names("PromptLab", in: "PromptLab wants to make changes."))
    }

    @Test func charactersThatDeceiveAreReasons() {
        #expect(reasons(replacing(0, with: "\u{201C}Prompt\u{200B}Lab\u{201D} would like to access the Camera.")).contains(.hiddenCharacters))
        // A Cyrillic "о".
        #expect(reasons(replacing(0, with: "\u{201C}Pr\u{43E}mptLab\u{201D} would like to access the Camera.")).contains(.mixedAlphabets))
    }
}

@Suite struct PlainTextTests {
    @Test func onlyLooksAreMadeEqual() {
        #expect(PlainText.of("\u{201C}A\u{201D}\u{A0}can\u{2019}t\n be") == "\"A\" can't be")
        #expect(PlainText.of("Allow") != PlainText.of("allow"))
    }

    @Test(arguments: [("", "", 0), ("abc", "", 3), ("kitten", "sitting", 3), ("Allow", "Allow", 0)])
    func distances(_ one: String, _ other: String, _ expected: Int) {
        #expect(PlainText.distance(one, other) == expected)
        #expect(PlainText.distance(other, one) == expected)
    }
}
