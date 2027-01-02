import AVFoundation
import AppKit
import Contacts
import dnssd
import EventKit
import Network
import PromptLabKit
import Security

/// Makes the real requests. Each needs a `VMPermit`, so none can be reached on
/// a Mac that is not a virtual machine.
struct Requests {
    let permit: VMPermit
    let path: String?

    /// The state that macOS reports without asking. Folders have no such call.
    func status(_ kind: PromptKind) -> String? {
        switch kind {
        case .documents, .desktop, .removableVolumes, .keychain, .adminPassword, .localNetwork: nil
        case .contacts: name(CNContactStore.authorizationStatus(for: .contacts).rawValue)
        case .calendar: name(EKEventStore.authorizationStatus(for: .event).rawValue)
        case .camera: name(AVCaptureDevice.authorizationStatus(for: .video).rawValue)
        case .microphone: name(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
        case .appleEvents: Answer(automationStatus: automation(ask: false)).result.rawValue
        case .accessibility: AXIsProcessTrusted() ? "trusted" : "not trusted"
        case .screenRecording: CGPreflightScreenCaptureAccess() ? "allowed" : "not allowed"
        case .inputMonitoring: CGPreflightListenEventAccess() ? "allowed" : "not allowed"
        }
    }

    func ask(_ kind: PromptKind) async -> Answer {
        switch kind {
        case .documents: list(NSHomeDirectory() + "/Documents")
        case .desktop: list(NSHomeDirectory() + "/Desktop")
        case .removableVolumes: list(path ?? "")
        case .contacts:
            await answer(kind) { try await CNContactStore().requestAccess(for: .contacts) }
        case .calendar:
            await answer(kind) { try await EKEventStore().requestFullAccessToEvents() }
        case .camera:
            await answer(kind) { await AVCaptureDevice.requestAccess(for: .video) }
        case .microphone:
            await answer(kind) { await AVCaptureDevice.requestAccess(for: .audio) }
        case .keychain: Answer(keychainStatus: readSampleItem())
        case .adminPassword: Answer(authorizationStatus: becomeAdministrator())
        case .localNetwork: await browse()
        case .appleEvents:
            Answer(automationStatus: automation(ask: true))
        case .accessibility:
            // Returns at once. A separate program shows the dialog.
            AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                ? Answer(.granted) : Answer(.undecided, "returned without waiting for an answer")
        // These return at once too. No picture is taken, and no key is read.
        case .screenRecording:
            CGRequestScreenCaptureAccess() ? Answer(.granted) : Answer(.undecided, "returned without waiting for an answer")
        case .inputMonitoring:
            CGRequestListenEventAccess() ? Answer(.granted) : Answer(.undecided, "returned without waiting for an answer")
        }
    }

    /// These calls return false both for a refusal and when nobody was asked.
    private func answer(_ kind: PromptKind, _ request: () async throws -> Bool) async -> Answer {
        do {
            if try await request() { return Answer(.granted) }
            return status(kind) == "notDetermined" ? Answer(.undecided) : Answer(.denied)
        } catch {
            let error = error as NSError
            let detail = "\(error.domain) \(error.code)"
            // Contacts reports a refusal as an error.
            return Answer(status(kind) == "denied" ? .denied : .failed, detail)
        }
    }

    /// Opening is what macOS checks. The names inside are never read.
    private func list(_ path: String) -> Answer {
        guard let folder = opendir(path) else { return Answer(errno: errno) }
        defer { closedir(folder) }
        errno = 0
        _ = readdir(folder)
        return Answer(errno: errno)
    }

    /// Asks about controlling the Finder, which always runs. No event is sent.
    private func automation(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
    }

    /// Asks for the secret of an item that another program made, so PromptLab is
    /// not on the item's list. The secret is dropped at once.
    private func readSampleItem() -> OSStatus {
        let query = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: PromptKind.sampleKeychainItem,
            kSecReturnData: true,
        ] as CFDictionary
        var secret: CFTypeRef?
        return SecItemCopyMatching(query, &secret)
    }

    /// Asks for the right to act as an administrator, and does nothing with it.
    private func becomeAdministrator() -> OSStatus {
        var authorization: AuthorizationRef?
        let created = AuthorizationCreate(nil, nil, [], &authorization)
        guard created == errAuthorizationSuccess, let authorization else { return created }
        defer { AuthorizationFree(authorization, [.destroyRights]) }
        return kAuthorizationRightExecute.withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { item in
                var rights = AuthorizationRights(count: 1, items: item)
                return AuthorizationCopyRights(
                    authorization, &rights, nil, [.interactionAllowed, .extendRights], nil)
            }
        }
    }

    /// Browses for a service that nobody offers. The browser is ready at once,
    /// also while the prompt is up, and hears only of a refusal. So a grant ends
    /// as `undecided`, after a wait that is longer than any test's.
    private func browse() async -> Answer {
        let browser = NWBrowser(for: .bonjour(type: PromptKind.sampleServiceType, domain: "local."), using: .tcp)
        defer { browser.cancel() }
        let (answers, answer) = AsyncStream.makeStream(of: Answer.self)
        browser.stateUpdateHandler = { state in
            switch state {
            case .waiting(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))):
                answer.yield(Answer(.denied, "kDNSServiceErr_PolicyDenied"))
            case .failed(let error):
                answer.yield(Answer(.failed, "\(error)"))
            default: break
            }
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(120))
            answer.yield(Answer(.undecided, "no refusal in 120 s"))
        }
        defer { timeout.cancel() }
        browser.start(queue: .global())
        return await answers.first { _ in true } ?? Answer(.failed)
    }

    /// Contacts, EventKit and AVFoundation number their states alike.
    private func name(_ status: Int) -> String {
        let names = ["notDetermined", "restricted", "denied", "authorized"]
        return names.indices.contains(status) ? names[status] : "\(status)"
    }
}
