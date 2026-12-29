/// A permission prompt on the screen. It never carries the window's title or
/// the name of a keychain item.
public struct Prompt: Equatable, Sendable {
    public var windowID: UInt32
    /// The program that draws the prompt, not the one that asks.
    public var ownerPID: Int32
    public var kind: PromptKind
    public var confidence: Confidence

    public init(windowID: UInt32, ownerPID: Int32, kind: PromptKind, confidence: Confidence) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.kind = kind
        self.confidence = confidence
    }
}
