#if !AVENKIN_PHONE_ONLY
import Foundation

/// What setup's Meta AI step says: before Meta AI opens, when it worked, and when it didn't.
enum SetupMetaAI {
    /// The row's title. In English, because it is also the catalog key the row is translated from.
    static var rowTitle: String { String(localized: "Meta AI Integration", comment: "Title of a setup row; Meta AI is an app's name.") }

    /// The row's button, as VoiceOver names it.
    static var buttonLabel: String { SetupPermission.grantLabel(for: rowTitle) }

    /// Said and shown before Meta AI is opened. Its camera question follows the approval at once,
    /// in Meta's app, where nothing says what depends on it.
    static var cameraQuestionLine: String {
        String(localized: "After you approve, Meta AI asks to let Avenkin use your glasses' camera. Allow it, because your glasses can't connect without it.")
    }

    /// Whether the step is finished. A listed pair is past registration whatever the state reads.
    static func isRegistered(stateRaw: Int, reachability: GlassesReachability) -> Bool {
        RegistrationFlow.isRegistered(stateRaw: stateRaw) || !reachability.links.isEmpty
    }

    /// What is still in the way once Meta AI has approved the app: the camera, or nothing. Meta AI
    /// lists a pair only once the camera is allowed, so a listed pair needs no other answer.
    static func cameraProblem(_ reachability: GlassesReachability) -> String? {
        guard reachability.links.isEmpty, !reachability.permission.isGranted else { return nil }
        if reachability.permission == .notChecked {
            return String(localized: "If your glasses don't connect, allow camera access in Settings › Devices & Privacy › Glasses.")
        }
        return RegistrationFlow.cameraAccessNeededMessage(reachability.permission)
    }

    /// Said when Meta AI has approved the app, with how its camera question ended.
    static func connectedLine(_ reachability: GlassesReachability) -> String {
        let connected = String(localized: "Meta AI connected") + ". "
        return connected + (cameraProblem(reachability) ?? String(localized: "Camera access is allowed."))
    }

    /// Said and shown when the step didn't finish: what got in the way, then the button that tries
    /// again, by the name it has on this page.
    ///
    /// An attempt Meta AI didn't approve gets the sentence every other screen gives for it. The
    /// status capsule's short line used to stand here, and it told someone Meta had refused to
    /// "approve it in the Meta AI app", which they can't.
    ///
    /// - Parameters:
    ///   - status: `GlassesConnectionService.connectionStatus` after the attempt. While nothing is
    ///     registered it holds `RegistrationFlow`'s reason, such as Meta AI not being installed,
    ///     which the diagnosis alone can't tell apart from a refusal.
    ///   - configStatus: as in `RegistrationFlow.connectFailureMessage`.
    ///   - bundleID: as in `RegistrationFlow.connectFailureMessage`.
    static func failureLine(reachability: GlassesReachability, status: String,
                            configStatus: MWDATConfigCheck.Status = .ok,
                            bundleID: String? = Bundle.main.bundleIdentifier) -> String {
        let explanation = RegistrationFlow.connectFailureMessage(
            reachability: reachability, configStatus: configStatus, bundleID: bundleID)
        let cause: String
        switch reachability.diagnosis {
        case .notAdded, .awaitingApproval:
            cause = saysWhy(status) ? status : explanation
        case .permissionNeeded, .noDeviceSeen, .linkDown, .linkComingUp, .connected:
            cause = explanation
        }
        let ended = cause.last.map { ".!?…。！？".contains($0) } ?? true
        return cause + (ended ? " " : ". ") + String(localized: "To try again, use \(buttonLabel).")
    }

    /// Whether a status says more than that Meta AI didn't approve the app. What the line reads
    /// before or during an attempt doesn't, and nor do the capsule's two short lines for a refusal,
    /// which `RegistrationFlow.connectFailureMessage` says in full.
    private static func saysWhy(_ status: String) -> Bool {
        let saysNoMore = [
            "", GlassesConnectionService.restingStatus, String(localized: "Registering…"),
            RegistrationFlow.approvalTimedOutStatus(),
            RegistrationFlow.registrationErrorMessage(.unauthorized, bundleID: RegistrationFlow.publishedBundleID),
        ]
        return !saysNoMore.contains(status)
    }
}
#endif
