/// A permission prompt on the screen. It never carries the window's title or
/// the name of a keychain item.
///
/// The three processes come from the log, so they are claims of macOS's log and not
/// proof. Nil means unknown, never "none" or "not this app".
public struct Prompt: Equatable, Sendable {
    public var windowID: UInt32
    /// The program that draws the prompt, not the one that asks.
    public var ownerPID: Int32
    /// In microseconds since 1970.
    public var ownerStart: Int64?
    public var kind: PromptKind
    public var confidence: Confidence
    /// Its window left the list when the screen was locked, so nobody can tell whether it
    /// is still open.
    public var isHidden = false
    /// What is asked for in the log's own words, such as `kTCCServiceCamera`, a right
    /// such as `system.privilege.admin`, or Gatekeeper's `NotDeveloperID`.
    public var permission: String?
    /// The program that wants something. For Gatekeeper, the app that is being opened.
    public var accessing: PromptProcess?
    /// The program that passed the request on to macOS. Often a part of macOS, such as
    /// sandboxd for folders, and otherwise the accessing process itself.
    public var requesting: PromptProcess?
    /// The app that macOS holds responsible, and names in a privacy prompt. For a
    /// command, that is the terminal app it runs in.
    public var responsible: PromptProcess?

    public init(windowID: UInt32, ownerPID: Int32, ownerStart: Int64? = nil, kind: PromptKind,
                confidence: Confidence, permission: String? = nil, accessing: PromptProcess? = nil,
                requesting: PromptProcess? = nil, responsible: PromptProcess? = nil) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerStart = ownerStart
        self.kind = kind
        self.confidence = confidence
        self.permission = permission
        self.accessing = accessing
        self.requesting = requesting
        self.responsible = responsible
    }
}

/// One process of a request. The coded form is that of the event format in
/// docs/promptwatch-events.md.
public struct PromptProcess: Equatable, Codable, Sendable {
    public var pid: Int32?
    /// In microseconds since 1970. Missing if the process was gone, or if another one
    /// has its PID now. Without it, the PID proves nothing.
    public var start: Int64?
    /// The app's or the program's file name.
    public var name: String?
    /// The bundle or signing ID, as the log gives it.
    public var identifier: String?
    public var path: String?
    /// From the nearest parent up to, but not including, launchd. Only for the
    /// accessing process.
    public var parents: [Parent]?
    /// False if `parents` stopped early, and otherwise nil.
    public var parentsComplete: Bool?

    public struct Parent: Equatable, Codable, Sendable {
        public var pid: Int32
        public var start: Int64

        public init(pid: Int32, start: Int64) {
            self.pid = pid
            self.start = start
        }
    }

    public init(pid: Int32? = nil, start: Int64? = nil, name: String? = nil, identifier: String? = nil,
                path: String? = nil, parents: [Parent]? = nil, parentsComplete: Bool? = nil) {
        self.pid = pid
        self.start = start
        self.name = name
        self.identifier = identifier
        self.path = path
        self.parents = parents
        self.parentsComplete = parentsComplete
    }
}
