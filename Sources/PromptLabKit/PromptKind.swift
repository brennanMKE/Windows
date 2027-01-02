/// The prompts that PromptLab can cause. The raw value is its argument.
///
/// To add one: add a case, make the request in PromptLab's `Requests.swift`,
/// add any usage description to `Info.plist`, and add a scenario.
public enum PromptKind: String, CaseIterable, Sendable {
    case documents
    case desktop
    case contacts
    case calendar
    case camera
    case microphone
    case appleEvents = "apple-events"
    case removableVolumes = "removable-volumes"
    case accessibility
    case screenRecording = "screen-recording"
    /// To listen to the keyboard.
    case inputMonitoring = "input-monitoring"
    case keychain
    case adminPassword = "admin-password"
    case localNetwork = "local-network"

    /// The keychain item that `keychain` reads. Another program has to make it.
    public static let sampleKeychainItem = "co.sstools.PromptLab.sample"

    /// The Bonjour service that `local-network` looks for. Nothing offers it, and
    /// `Info.plist` has to list it.
    public static let sampleServiceType = "_promptlab-test._tcp"

    /// Whether the request needs `--path`, because the place is not fixed.
    public var needsPath: Bool { self == .removableVolumes }

    /// The Info.plist key without which macOS refuses, or ends the app, instead
    /// of asking. Folder, Accessibility, Screen Recording, Input
    /// Monitoring and password prompts work without one.
    public var usageDescriptionKey: String? {
        switch self {
        case .documents: "NSDocumentsFolderUsageDescription"
        case .desktop: "NSDesktopFolderUsageDescription"
        case .contacts: "NSContactsUsageDescription"
        case .calendar: "NSCalendarsFullAccessUsageDescription"
        case .camera: "NSCameraUsageDescription"
        case .microphone: "NSMicrophoneUsageDescription"
        case .appleEvents: "NSAppleEventsUsageDescription"
        case .removableVolumes: "NSRemovableVolumesUsageDescription"
        case .localNetwork: "NSLocalNetworkUsageDescription"
        case .accessibility, .screenRecording, .inputMonitoring, .keychain, .adminPassword: nil
        }
    }
}
