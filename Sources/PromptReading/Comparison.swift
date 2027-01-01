/// What the three sources say about one prompt, side by side.
///
/// The picture and Accessibility tell what the prompt says, and the log who asks for
/// what. They count as agreeing only if nothing at all speaks against it: whatever is
/// missing, unread or different is a reason, and one reason is enough.
public struct Comparison: Codable, Equatable, Sendable {
    /// One element of Accessibility and what the picture has in its place.
    public struct Element: Codable, Equatable, Sendable {
        public var element: WindowElement
        /// Nil if text recognition found nothing there.
        public var recognized: String?
        /// The lowest of its lines.
        public var confidence: Double?
        /// How many characters differ. Nil if there is nothing to compare.
        public var errors: Int?
    }

    public enum Reason: String, Codable, Sendable, CaseIterable {
        /// Accessibility gave no text, or no button with a title.
        case accessibilityIncomplete = "accessibility-incomplete"
        /// Without places, text and picture cannot be matched.
        case placesUnknown = "places-unknown"
        /// No text was recognized at all, as in an empty picture.
        case nothingRecognized = "nothing-recognized"
        /// Accessibility has a text that the picture does not show there.
        case textNotInPicture = "text-not-in-picture"
        case textDiffers = "text-differs"
        /// The picture shows a text that Accessibility does not have.
        case textOnlyInPicture = "text-only-in-picture"
        case lowConfidence = "low-confidence"
        /// The log has no line for this prompt.
        case notInLog = "not-in-log"
        case programUnknown = "program-unknown"
        /// The prompt does not name the program that the log names.
        case otherProgram = "other-program"
        /// The words of the prompt are not those of the kind that the log names.
        case otherKind = "other-kind"
        /// There are no known words for this kind.
        case kindNotChecked = "kind-not-checked"
        case hiddenCharacters = "hidden-characters"
        case mixedAlphabets = "mixed-alphabets"
    }

    public var elements: [Element]
    /// Lines that belong to no element.
    public var onlyInPicture: [RecognizedLine]
    public var reasons: [Reason]
    public var agrees: Bool { reasons.isEmpty }

    /// The words that macOS 26 uses, in English, in the text of each kind of prompt.
    /// All of them must be there. The other kinds are not known well enough.
    static let words: [String: [String]] = [
        "folder": ["access files in your", "folder"],
        "contacts": ["Contacts"],
        "calendar": ["Calendar"],
        "camera": ["Camera"],
        "microphone": ["Microphone"],
        "automation": ["wants access to control"],
        "accessibility": ["control this computer using accessibility features"],
        "local-network": ["find devices on local networks"],
        "keychain": ["in your keychain"],
        "password": ["Enter your password to allow this"],
    ]
    /// Gatekeeper says one of these.
    static let gatekeeperWords = [
        "is an app downloaded from the Internet", "Not Opened", "is damaged and can't be opened",
    ]

    public init(elements described: [WindowElement], recognized: [RecognizedLine], log: LogClaim?,
                lowConfidence: Double = 0.5) {
        var found: Set<Reason> = []

        // Each line goes to the element around its middle, and to the smallest if
        // there are several. Text recognition may join lines or split them.
        var lines: [Int: [RecognizedLine]] = [:]
        var rest: [RecognizedLine] = []
        for line in recognized {
            let around = described.indices.filter {
                described[$0].box?.contains(line.box.middle, margin: 2) ?? false
            }
            let smallest = around.min {
                let one = described[$0].box!, other = described[$1].box!
                return one.width * one.height < other.width * other.height
            }
            if let smallest { lines[smallest, default: []].append(line) } else { rest.append(line) }
        }

        elements = described.indices.map { index in
            let element = described[index]
            let own = Self.inReadingOrder(lines[index] ?? [])
            guard !own.isEmpty else { return Element(element: element) }
            let text = own.map(\.text).joined(separator: " ")
            return Element(
                element: element, recognized: text, confidence: own.map(\.confidence).min(),
                errors: element.text.isEmpty ? nil : PlainText.distance(PlainText.of(element.text), PlainText.of(text)))
        }
        onlyInPicture = Self.inReadingOrder(rest)

        let texts = described.filter { $0.role == .text && !$0.text.isEmpty }
        let buttons = described.filter { $0.role == .button && !$0.text.isEmpty }
        if texts.isEmpty || buttons.isEmpty { found.insert(.accessibilityIncomplete) }
        if described.contains(where: { !$0.text.isEmpty && $0.box == nil }) { found.insert(.placesUnknown) }
        if recognized.isEmpty { found.insert(.nothingRecognized) }
        for element in elements {
            if let errors = element.errors {
                if errors > 0 { found.insert(.textDiffers) }
            } else if !element.element.text.isEmpty {
                found.insert(.textNotInPicture)
            } else if element.recognized != nil, element.element.role == .text {
                // A button without a title has a symbol, and a field its placeholder.
                found.insert(.textOnlyInPicture)
            }
        }
        if !onlyInPicture.isEmpty { found.insert(.textOnlyInPicture) }
        if recognized.contains(where: { $0.confidence < lowConfidence }) { found.insert(.lowConfidence) }

        let all = described.map(\.text) + [log?.program ?? ""]
        if all.contains(where: PlainText.hidesCharacters) { found.insert(.hiddenCharacters) }
        if all.contains(where: PlainText.mixesAlphabets) { found.insert(.mixedAlphabets) }

        if let log, log.isCertain {
            // Accessibility's words, because they are exact. The picture is compared
            // with them above.
            let said = texts.map { PlainText.of($0.text) }
            if let program = log.program.map(PlainText.of), !program.isEmpty {
                if !said.contains(where: { Self.names(program, in: $0) }) { found.insert(.otherProgram) }
            } else {
                found.insert(.programUnknown)
            }
            let whole = said.joined(separator: "\n")
            if log.kind == "gatekeeper" {
                if !Self.gatekeeperWords.contains(where: whole.contains) { found.insert(.otherKind) }
            } else if let words = Self.words[log.kind] {
                if !words.allSatisfy(whole.contains) { found.insert(.otherKind) }
            } else {
                found.insert(.kindNotChecked)
            }
        } else {
            found.insert(.notInLog)
        }
        reasons = Reason.allCases.filter(found.contains)
    }

    /// Whether macOS names this program in the text: in quotation marks, or without
    /// them at the start, as in prompts for a password. Anywhere else, the words may be
    /// those of the app itself, which can explain its request as it likes.
    static func names(_ program: String, in text: String) -> Bool {
        text.hasPrefix("\"\(program)\" ") || text.hasPrefix("\(program) wants to ")
            || text.hasPrefix("Allow \"\(program)\" to ")
    }

    /// From top to bottom, and from left to right where lines are side by side.
    static func inReadingOrder(_ lines: [RecognizedLine]) -> [RecognizedLine] {
        var rows: [[RecognizedLine]] = []
        for line in lines.sorted(by: { $0.box.middle.y < $1.box.middle.y }) {
            if let first = rows.last?.first,
               line.box.middle.y - first.box.middle.y < min(first.box.height, line.box.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { $0.sorted { $0.box.x < $1.box.x } }
    }
}

extension Comparison.Element {
    init(element: WindowElement) {
        self.init(element: element, recognized: nil, confidence: nil, errors: nil)
    }
}
