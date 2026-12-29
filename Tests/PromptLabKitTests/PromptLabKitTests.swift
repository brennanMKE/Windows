import Foundation
import Security
import Testing
@testable import PromptLabKit

// None of these make a request. They test the decisions around one.

@Suite struct VMPermitTests {
    @Test func aVirtualMachineIsAllowed() throws {
        _ = try VMPermit.check(flag: 1)
    }

    @Test(arguments: [nil, 0, -1, 2] as [Int32?])
    func anythingElseIsRefused(_ flag: Int32?) {
        #expect(throws: VMPermit.Refusal.self) { try VMPermit.check(flag: flag) }
    }
}

@Suite struct PromptKindTests {
    @Test func onlyRemovableVolumesNeedsAPath() {
        #expect(PromptKind.allCases.filter(\.needsPath) == [.removableVolumes])
    }

    /// Without its description, macOS refuses or ends the app and never asks.
    @Test(arguments: PromptKind.allCases)
    func theBundleDescribesTheUse(_ kind: PromptKind) throws {
        guard let key = kind.usageDescriptionKey else { return }
        let text = try #require(try info()[key] as? String)
        #expect(!text.isEmpty)
    }

    /// An app has to list the services that it browses for.
    @Test func theBundleListsTheBonjourService() throws {
        #expect(try info()["NSBonjourServices"] as? [String] == [PromptKind.sampleServiceType])
    }

    private func info() throws -> [String: Any] {
        let plist = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/PromptLab/Info.plist")
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
        return try #require(info as? [String: Any])
    }
}

@Suite struct AnswerTests {
    @Test func errnoSeparatesARefusalFromAnError() {
        #expect(Answer(errno: 0).result == .granted)
        #expect(Answer(errno: EPERM).result == .denied)
        #expect(Answer(errno: ENOENT).result == .failed)
        #expect(Answer(errno: EACCES).result == .failed)
    }

    @Test func automationStatusSeparatesARefusalFromAnError() {
        #expect(Answer(automationStatus: 0).result == .granted)
        #expect(Answer(automationStatus: -1743).result == .denied)
        #expect(Answer(automationStatus: -1744).result == .undecided)
        #expect(Answer(automationStatus: -600).result == .failed)
        #expect(Answer(automationStatus: -50) == Answer(.failed, "OSStatus -50"))
    }

    @Test func keychainStatusSeparatesARefusalFromAnError() {
        #expect(Answer(keychainStatus: errSecSuccess).result == .granted)
        #expect(Answer(keychainStatus: errSecUserCanceled).result == .denied)
        #expect(Answer(keychainStatus: errSecAuthFailed).result == .denied)
        #expect(Answer(keychainStatus: errSecInteractionNotAllowed).result == .undecided)
        #expect(Answer(keychainStatus: errSecItemNotFound).result == .failed)
        #expect(Answer(keychainStatus: -50) == Answer(.failed, "OSStatus -50"))
    }

    @Test func authorizationStatusSeparatesARefusalFromAnError() {
        #expect(Answer(authorizationStatus: errAuthorizationSuccess).result == .granted)
        #expect(Answer(authorizationStatus: errAuthorizationCanceled).result == .denied)
        #expect(Answer(authorizationStatus: errAuthorizationDenied).result == .denied)
        #expect(Answer(authorizationStatus: errAuthorizationInteractionNotAllowed).result == .undecided)
        #expect(Answer(authorizationStatus: -50) == Answer(.failed, "OSStatus -50"))
    }
}

@Suite struct LabEventTests {
    private let time = Date(timeIntervalSince1970: 0)

    @Test func askingIsOneJSONLine() throws {
        let line = try LabEvent(.asking, kind: .appleEvents, time: time, pid: 7, statusBefore: "undecided").line()
        #expect(line == #"{"event":"asking","kind":"apple-events","pid":7,"statusBefore":"undecided","time":"1970-01-01T00:00:00Z"}"#)
    }

    @Test func answeredCarriesTheAnswerAndItsDetail() throws {
        let line = try LabEvent(
            .answered, kind: .desktop, time: time, pid: 7, answer: Answer(errno: EPERM), seconds: 1.23456
        ).line()
        #expect(line == #"{"answer":"denied","detail":"EPERM","event":"answered","kind":"desktop","pid":7,"seconds":1.235,"time":"1970-01-01T00:00:00Z"}"#)
    }

    @Test func refusedSaysWhy() throws {
        let line = try LabEvent(.refused, kind: .camera, time: time, pid: 7, detail: "not a VM").line()
        #expect(line.contains(#""detail":"not a VM","event":"refused""#))
    }
}
