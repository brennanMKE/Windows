/// What a prompt is about. The raw values are part of the event format in
/// docs/promptwatch-events.md. Later versions may add some.
public enum PromptKind: String, CaseIterable, Codable, Sendable {
    /// The Desktop, Documents or Downloads folder.
    case folder
    case removableVolumes = "removable-volumes"
    case contacts
    case calendar
    case camera
    case microphone
    /// One app wants to control another.
    case automation
    case accessibility
    /// The first request to record the screen. The reminder that follows later is `privacy`.
    case screenRecording = "screen-recording"
    /// To receive what is typed in any app.
    case inputMonitoring = "input-monitoring"
    case localNetwork = "local-network"
    /// macOS asks about, or refuses, an app that is being opened.
    case gatekeeper
    /// A program wants to use a keychain item.
    case keychain
    /// An administrator's password.
    case password
    /// One of the last two, and nothing says which.
    case keychainOrPassword = "keychain-or-password"
    /// Any other privacy prompt, or one of an unknown kind. With the confidence
    /// `possible` it may be an ordinary alert.
    case privacy
}

/// Whether a window is a prompt at all. What the kind leaves open is in the kind.
public enum Confidence: String, Codable, Sendable {
    /// It is a prompt: its owner draws nothing else, or macOS logged it.
    case certain
    /// Its owner also draws windows that are not prompts, and no log line says that
    /// this is one.
    case possible
}
