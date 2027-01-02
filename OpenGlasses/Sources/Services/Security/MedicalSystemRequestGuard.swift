import Foundation

/// A request iOS makes to Apple's servers because the app asked a system framework to.
///
/// ``NetworkRoute`` lists the connections the app opens itself, so these have no route there: the
/// transport is Apple's. What they carry is still the wearer's (their voice, where they are, the
/// place they asked for), so Medical Compliance's Local LLM Only has to cover them too. Weather and
/// music are guarded where they are called, by the routes their own downloads have.
enum SystemRequest: String, CaseIterable, Sendable {
    /// `SFSpeechRecognizer` without `requiresOnDeviceRecognition`.
    case speechRecognition
    /// `MKLocalSearch`.
    case placeSearch
    /// `MKDirections`.
    case directions
    /// `MKGeocodingRequest` and `MKReverseGeocodingRequest`.
    case addressLookup
    /// A drawn `Map`, whose tiles say where it is looking.
    case mapTiles
}

/// A ``SystemRequest`` stopped by Local LLM Only. Its description is the sentence every other
/// refusal of the mode uses, so the mode reads as the cause and not the feature.
struct SystemRequestRefusal: Error, Equatable, LocalizedError {
    let request: SystemRequest
    var errorDescription: String? {
        request == .speechRecognition ? Self.speechMessage : MedicalEgressRefusal.userMessage
    }

    /// Said and shown when there is nothing on the phone that can hear the wearer's language.
    static var speechMessage: String {
        String(localized: "Avenkin can't listen right now. Local LLM Only is on, and this iPhone can't recognize your speech language by itself.",
               comment: "Medical Compliance's Local LLM Only setting stops speech going to Apple's servers, and the chosen language has no recognition on the phone.")
    }
}

/// Whether a ``SystemRequest`` may be made while Medical Compliance is in Local LLM Only mode.
/// The mode is ``MedicalEgressGuard/currentMode``, the seam the routes use.
enum MedicalSystemRequestGuard {

    /// How a speech request may be made.
    enum Recognition: Equatable {
        /// Set `requiresOnDeviceRecognition`.
        case onDevice
        /// Apple may use its servers.
        case serverAllowed
        /// Don't listen: only Apple's servers can hear this language.
        case refused
    }

    // MARK: - Pure decisions

    static func decide(_ request: SystemRequest, mode: MedicalEgressGuard.Mode) -> SystemRequestRefusal? {
        mode.isEnforcing ? SystemRequestRefusal(request: request) : nil
    }

    /// `wantsOnDevice` is the caller's own reason to stay on the phone, which still gives way to the
    /// servers where the language needs them. The mode never does.
    static func recognition(wantsOnDevice: Bool, localeSupportsOnDevice: Bool,
                            mode: MedicalEgressGuard.Mode) -> Recognition {
        if mode.isEnforcing { return localeSupportsOnDevice ? .onDevice : .refused }
        return wantsOnDevice && localeSupportsOnDevice ? .onDevice : .serverAllowed
    }

    // MARK: - Live call sites

    static func allows(_ request: SystemRequest) -> Bool {
        decide(request, mode: MedicalEgressGuard.currentMode()) == nil
    }

    static func check(_ request: SystemRequest) throws {
        if let refusal = decide(request, mode: MedicalEgressGuard.currentMode()) { throw refusal }
    }

    static func recognition(wantsOnDevice: Bool = false, localeSupportsOnDevice: Bool) -> Recognition {
        recognition(wantsOnDevice: wantsOnDevice, localeSupportsOnDevice: localeSupportsOnDevice,
                    mode: MedicalEgressGuard.currentMode())
    }
}

/// A service that keeps a speech request open, and has to ask again when the mode changes.
@MainActor
protocol MedicalSpeechListener: AnyObject {
    /// Medical Compliance or Local LLM Only changed. With the mode on, no request that may use
    /// Apple's servers can stay open. Must be safe to call when nothing is running.
    func medicalLocalOnlyChanged(enforcing: Bool)
}
