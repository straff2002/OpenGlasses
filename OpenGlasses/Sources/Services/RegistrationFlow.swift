import Foundation
#if !AVENKIN_PHONE_ONLY
import MWDATCore
#endif
/// Pure policy for the Meta registration wait — the setup step that most often blocks users
/// (the DAT permission gate is *the* onboarding blocker).
///
/// `Wearables.startRegistration()` returns *before* the user has approved the app inside the Meta
/// AI companion app; `registrationState` only reaches the camera/mic-capable value once they do,
/// and that approval has been observed to take ~25 s. The old 10 s deadline gave up while the user
/// was still tapping through Meta AI, leaving a "connected but nothing works" state — and the
/// status shown was a raw internal state number, not something the user could act on.
enum RegistrationFlow {
    /// How long to keep polling for the Meta AI approval before giving up (still with guidance).
    static let approvalDeadlineSeconds: Int64 = 25
    /// `registrationState` raw value at which camera/mic capabilities become available.
    static let registeredStateRawValue = 3

    static func isRegistered(stateRaw: Int) -> Bool { stateRaw >= registeredStateRawValue }

    /// Whether a Connect press should hand off to Meta AI to register: only while not registered.
    ///
    /// A registered app has nothing to gain from asking again, and asking can cost it the pair.
    /// Developers report that `startRegistration()` on an app that is already registered resets
    /// Meta AI's Developer Mode registration, after which every session start fails with "the DAT
    /// app on the glasses needs an update" until the wearer unregisters and registers again. The
    /// reports come from the SDK's issue trackers, not from our own hardware, but the guard costs
    /// nothing: a registered wearer's Connect goes straight to the wait below, which is what the
    /// `.alreadyRegistered` catch already did once the SDK had thrown.
    static func shouldStartRegistration(stateRaw: Int) -> Bool { !isRegistered(stateRaw: stateRaw) }

    /// The bundle ID the published app ships under. A contributor build signs with its own, and
    /// that is what separates "Meta hasn't let this wearer in" from "this build's link-back is
    /// broken" — the two stall registration identically.
    static let publishedBundleID = "com.openglasses.app"

    /// The app's name as Meta AI shows it to the wearer, so the copy names what they approve.
    static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "this app"
    }

    #if !AVENKIN_PHONE_ONLY
    /// User-facing connection status — tells the user what to *do*, never an internal state number.
    static func status(stateRaw: Int, appName: String = RegistrationFlow.appName) -> String {
        isRegistered(stateRaw: stateRaw)
            ? String(localized: "Waiting for device…")
            : String(localized: "Approve \(appName) in the Meta AI app to continue…")
    }

    /// Status once the approval deadline passes without registration. Sized for the status
    /// capsule, and worded for both causes the deadline cannot tell apart: the wearer is still
    /// tapping through Meta AI, or Meta refused them.
    static func approvalTimedOutStatus(appName: String = RegistrationFlow.appName) -> String {
        String(localized: "Meta AI hasn't approved \(appName) yet. Approve it in the Meta AI app.")
    }

    /// What to say *before* the hand-off to Meta AI, where a wearer Meta has not let in sees only
    /// "Internal error — The operation could not be completed" and nothing that names the gate.
    /// Three testers reported exactly that on 2026-10-08. The after-the-fact copy
    /// (`notApprovedMessage`) still applies; this one spares them the round trip.
    ///
    /// Developer Mode is named as a developer's route, not anyone's: since 2026-12-09 Meta lets
    /// only a verified developer account switch it on, so a tester told to "turn on Developer
    /// Mode" would find a switch that does nothing for them. The path is Meta's own, from its
    /// getting-started guide: Settings › App Info, then the version number five times.
    static func beforeHandoffMessage(appName: String = RegistrationFlow.appName) -> String {
        String(localized: "Meta AI opens next to approve \(appName). If it shows an \"Internal error\", Meta hasn't approved it for your account yet. Come back here and try again later. Verified Meta developers can turn on Developer Mode in Meta AI (Settings › App Info › tap the version number five times).")
    }

    /// The full explanation for a wearer Meta did not let in.
    ///
    /// Outside Developer Mode, Meta registers a distributed app only for wearers invited to its
    /// release channel. Everyone else is refused inside Meta AI and lands back here with the
    /// registration never completing — which, before this copy, showed them either nothing or
    /// advice about AppLink domains meant for people building the app themselves.
    ///
    /// It says what happened, what to do next, and nothing about who may join (owner, 2026-12-30).
    /// Developer Mode is said to need a verified Meta developer account, so nobody without one goes
    /// looking for it.
    static func notApprovedMessage(appName: String = RegistrationFlow.appName) -> String {
        String(localized: "Meta AI didn't let \(appName) connect to your glasses. Check that they're connected in the Meta AI app, then try again. If it happens again, send us a report from Settings › Diagnostics & Support. You can use Developer Mode in the Meta AI app, but only with a verified Meta developer account.")
    }

    /// What to tell the wearer when Meta AI's callback reports a failure, or nil when the failure
    /// is not one they can act on (an unregistration callback).
    #if !AVENKIN_PHONE_ONLY
    static func callbackFailureMessage(_ error: WearablesHandleURLError,
                                       appName: String = RegistrationFlow.appName) -> String? {
        switch error {
        case .registrationError:
            return notApprovedMessage(appName: appName)
        case .unregistrationError:
            return nil
        @unknown default:
            return nil
        }
    }
    #endif

    /// Short, actionable copy for a registration failure.
    ///
    /// Two reasons this exists rather than `error.localizedDescription`. The SDK's own text
    /// describes the SDK's state ("User is already registered"), not what the wearer should do —
    /// and it is rendered in the status capsule, which is sized for "Glasses Idle", so a sentence
    /// is truncated to its first few words. Device-traced 2026-08-23: the truncation cut exactly
    /// the word that would have shown the error was benign.
    ///
    /// `alreadyRegistered` is not in the failure set — `connect()` treats it as success, because
    /// it is the normal state on every connect after the first.
    #if !AVENKIN_PHONE_ONLY
    static func registrationErrorMessage(_ error: RegistrationError,
                                         bundleID: String? = Bundle.main.bundleIdentifier) -> String {
        switch error {
        case .alreadyRegistered:
            // Unreachable from `connect()`, which handles this as success. Mapped anyway so a
            // future caller cannot turn it back into a scary string by accident.
            return String(localized: "Already registered — connecting…")
        case .metaAINotInstalled:
            return String(localized: "Install the Meta AI app and pair your glasses there first.")
        case .networkUnavailable:
            return String(localized: "No network. Registration needs a connection — reconnect and try again.")
        // DAT 1.0 removed `.timeout` (not in its changelog). Our own `approvalDeadlineSeconds`
        // still bounds the wait, and whatever the SDK reports instead lands in `.unknown` or
        // `@unknown default`, whose copy already says what to do.
        case .configurationInvalid:
            return MWDATConfigCheck.message(for: .ok) ?? "This build's Meta SDK configuration is invalid."
        case .unauthorized:
            // DAT 1.1.0: Meta refuses to let this app register at all, before Meta AI opens.
            // Meta doesn't say what it checked. On the published app its credentials are the real
            // ones, so the likely cause is a wearer outside the release channel; on any other
            // build it is that build's credentials. Same split as `connectFailureMessage`.
            // `registrationErrorNotice` carries the fuller sentence.
            if bundleID == publishedBundleID {
                return String(localized: "Meta hasn't approved \(appName) for glasses yet.")
            }
            // Contributor-facing, like `MWDATConfigCheck`'s diagnoses: plain English.
            return "Meta refused this build's glasses credentials."
        case .unknown:
            return String(localized: "Registration failed. Restart the glasses and try again.")
        @unknown default:
            return String(localized: "Registration failed. Restart the glasses and try again.")
        }
    }
    #endif

    /// The notice posted when registration fails: the capsule's line, except where there is more
    /// to say than the capsule holds. For DAT 1.1.0's `.unauthorized` that is what to do next on the
    /// published app, and what to check on any other build — a placeholder or unexpanded
    /// credential first, when `MWDATConfigCheck` finds one.
    #if !AVENKIN_PHONE_ONLY
    static func registrationErrorNotice(_ error: RegistrationError,
                                        configStatus: MWDATConfigCheck.Status = .ok,
                                        bundleID: String? = Bundle.main.bundleIdentifier) -> String {
        guard case .unauthorized = error else {
            return registrationErrorMessage(error, bundleID: bundleID)
        }
        if bundleID == publishedBundleID { return notApprovedMessage() }
        if let configProblem = MWDATConfigCheck.message(for: configStatus) { return configProblem }
        return "Meta refused to register this build. Check that MWDAT.MetaAppID, ClientToken and TeamID match your project in Wearables Developer Center, and that your Meta account is in the release channel the project's current version is assigned to — or leave MetaAppID empty to use Developer Mode."
    }
    #endif

    /// Failure message for a connect that gave up — names what is in the way instead of a bare
    /// "Could not connect to glasses" (issue #246: that string hid a broken registration
    /// link-back for an entire debugging evening). Still actionable, now also diagnosable.
    ///
    /// It reads the reachability diagnosis (Plan HX P3), so each cause gets its own sentence. The
    /// one this replaces, for every registered pair, was "registered but no device appeared" with
    /// a raw state number, and it named neither the camera permission nor Developer Mode's
    /// one-app-at-a-time limit: the two likeliest causes for someone who has just paired.
    ///
    /// `configStatus` lets a bad MWDAT config pre-empt the generic advice while registration has
    /// not landed: a placeholder app ID stalls registration in exactly the same way a missed
    /// link-back does, and telling the user to re-approve in Meta AI when the *build* is
    /// misconfigured sends them down the wrong path for hours. Past registration the credentials
    /// demonstrably worked, so it is not consulted. Defaults to `.ok`.
    ///
    /// `bundleID` picks the audience for a stalled registration: on the published app the likely
    /// cause is that Meta hasn't let this wearer in, so it gets `notApprovedMessage`; a contributor
    /// build keeps the link-back diagnosis, which is the likely cause there.
    static func connectFailureMessage(reachability: GlassesReachability,
                                      configStatus: MWDATConfigCheck.Status = .ok,
                                      bundleID: String? = Bundle.main.bundleIdentifier,
                                      appName: String = RegistrationFlow.appName) -> String {
        switch reachability.diagnosis {
        case .notAdded, .awaitingApproval:
            if let configProblem = MWDATConfigCheck.message(for: configStatus) {
                return configProblem
            }
            if bundleID == publishedBundleID {
                return notApprovedMessage(appName: appName)
            }
            return String(localized: "Glasses registration didn't complete. If you approved \(appName) in the Meta AI app and this persists, the approval link-back may not be reaching this app — on a custom build, verify the AppLink domain and associated-domains entitlement match your bundle ID.")
        case .permissionNeeded:
            return cameraAccessNeededMessage(reachability.permission, appName: appName)
        case .noDeviceSeen:
            return String(localized: "Camera access is allowed, but Meta AI hasn't shown \(appName) your glasses. Wake them, check that they're connected in the Meta AI app and that no other glasses app is using Developer Mode, then try again.")
        case .linkDown:
            return String(localized: "Your glasses are out of reach. Check that they're switched on, out of their case and nearby.")
        case .linkComingUp:
            return String(localized: "Your glasses are still connecting. Give them a moment.")
        case .connected:
            // Not a failure, and not reachable from `connectGlasses()`, which returns before this
            // once the link is up. Worded anyway so no caller can print an empty error.
            return String(localized: "Your glasses are connected.")
        }
    }

    /// The sentence for a registered pair Meta AI lists no device for, by what is known about the
    /// camera permission. The row that asks is on Devices & Privacy › Glasses, so each says so.
    static func cameraAccessNeededMessage(_ permission: GlassesCameraPermission,
                                          appName: String = RegistrationFlow.appName) -> String {
        switch permission {
        case .declined:
            return String(localized: "Camera access wasn't allowed in Meta AI, and your glasses can't connect to \(appName) without it. Try again in Settings › Devices & Privacy › Glasses and allow it there.")
        case .phoneCameraDenied:
            return String(localized: "\(appName) isn't allowed to use the camera on this iPhone, which glasses camera access needs first. Turn Camera on for \(appName) in the iPhone's Settings app, then try again.")
        case .failed(let summary):
            return String(localized: "\(appName) couldn't check camera access with Meta AI (\(GlassesCameraPermission.reason(summary))). Make sure the Meta AI app is installed and \(appName) is still approved in it, then try again in Settings › Devices & Privacy › Glasses.")
        case .notChecked, .notGranted, .granted:
            return String(localized: "\(appName) is approved in Meta AI, but camera access isn't allowed there yet, and Meta AI shows \(appName) your glasses only once it is. Allow it in Settings › Devices & Privacy › Glasses.")
        }
    }
    #endif
}
