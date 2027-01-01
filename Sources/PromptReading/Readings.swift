/// A place in a window, in points from its top left corner.
public struct Box: Codable, Equatable, Sendable {
    public var x, y, width, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var middle: (x: Double, y: Double) { (x + width / 2, y + height / 2) }

    func contains(_ point: (x: Double, y: Double), margin: Double = 0) -> Bool {
        point.x >= x - margin && point.x <= x + width + margin
            && point.y >= y - margin && point.y <= y + height + margin
    }
}

/// One line that text recognition found in the picture of a window.
public struct RecognizedLine: Codable, Equatable, Sendable {
    public var text: String
    /// From 0 to 1, as Vision gives it.
    public var confidence: Double
    public var box: Box

    public init(_ text: String, confidence: Double = 1, box: Box) {
        self.text = text
        self.confidence = confidence
        self.box = box
    }
}

/// One element of a window that Accessibility describes.
public struct WindowElement: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case text, button, field
        /// Its content is never read.
        case secureField = "secure-field"
    }

    public var role: Role
    /// The text, a button's title, or what a field shows. Empty if macOS gives none.
    public var text: String
    /// What macOS says about an element without a title, such as "Help".
    public var detail: String?
    public var enabled: Bool?
    /// Nil if macOS does not say where it is.
    public var box: Box?

    public init(_ role: Role, _ text: String, detail: String? = nil, enabled: Bool? = nil, box: Box? = nil) {
        self.role = role
        self.text = text
        self.detail = detail
        self.enabled = enabled
        self.box = box
    }
}

/// What the system log says about the prompt, by way of PromptKit.
public struct LogClaim: Codable, Equatable, Sendable {
    /// A raw value of PromptKit's `PromptKind`.
    public var kind: String
    /// The name that the prompt should show.
    public var program: String?
    /// Whether a log line was found for this window.
    public var isCertain: Bool

    public init(kind: String, program: String?, isCertain: Bool) {
        self.kind = kind
        self.program = program
        self.isCertain = isCertain
    }
}
