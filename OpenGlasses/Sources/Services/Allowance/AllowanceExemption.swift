import Foundation

/// Plan NH §2 — who is never counted and never refused. Pure: every signal is passed in, so each
/// exemption is a value test and nothing here reads StoreKit, a licence, the accessibility state or
/// the build.
///
/// An exempt user's time is not recorded at all, and they never see a counter.
enum AllowanceExemption {

    struct Inputs: Equatable {
        // 1. A paid tier or licence (decision 6).
        /// The Standard subscription.
        var standardActive = false
        /// The My Manuals subscription.
        var myManualsActive = false
        /// Field Assist at any tier: a store subscription, a licence code or an organisation's
        /// licence (`FieldAssistEntitlement`).
        var fieldAssistGranted = false
        /// Medical Compliance (`StoreKitService.isMedicalComplianceActive`).
        var medicalActive = false
        /// An organisation profile is in force (`PolicyEnvelope.isManaged`).
        var organisationProfile = false
        /// StoreKit has not yet read this phone's purchases. Unknown is not "none": a subscriber is
        /// never refused in the second before their receipt is read.
        var purchasesUnread = false

        // 2. Quick help seeing (owner 2026-12-26, in place of decision 4). VoiceOver, Accessibility
        // mode and a Live mode remove no limit: what is free is the help, for everyone.
        /// This turn asks for quick help (`QuickHelpTurnRecognizer`), or follows straight on from it.
        var quickHelpTurn = false

        // 3. First aid (decision 5).
        /// This turn asks for first aid (`FirstAidTurnRecognizer`).
        var firstAidTurn = false
        /// A first-aid protocol, CPR or AED guidance, is running.
        var firstAidSessionActive = false

        // 4. The build (decision 9).
        /// Installed from the App Store. TestFlight, Xcode and the simulator are unmetered…
        var isStoreBuild = false
        /// …unless the developer setting "Meter as a store build" is on.
        var meterAsStoreBuild = false
    }

    enum Reason: String, Equatable, CaseIterable {
        case paidTier
        case purchasesUnread
        case quickHelp
        case firstAid
        case unmeteredBuild
    }

    /// Every reason that applies, in a fixed order.
    static func reasons(_ inputs: Inputs) -> [Reason] {
        var reasons: [Reason] = []
        if inputs.standardActive || inputs.myManualsActive || inputs.fieldAssistGranted
            || inputs.medicalActive || inputs.organisationProfile {
            reasons.append(.paidTier)
        }
        if inputs.purchasesUnread { reasons.append(.purchasesUnread) }
        if inputs.quickHelpTurn { reasons.append(.quickHelp) }
        if inputs.firstAidTurn || inputs.firstAidSessionActive { reasons.append(.firstAid) }
        if !inputs.isStoreBuild && !inputs.meterAsStoreBuild { reasons.append(.unmeteredBuild) }
        return reasons
    }

    static func isExempt(_ inputs: Inputs) -> Bool { !reasons(inputs).isEmpty }
}
