import Foundation

/// Meta's two update screens that Settings › Devices & Privacy › Glasses opens through the SDK
/// ("Update Glasses App", "Update Glasses Firmware"), and the log line each press leaves.
///
/// A report from build 846 showed a camera refused with `datAppOnTheGlassesUpdateRequired`
/// before and after an app relaunch. The spoken fix was the "Update Glasses App" button. Nothing
/// in the report could say whether the wearer pressed it, or whether Meta AI opened when they did.
/// The two answers call for different next steps: point the wearer at the button again, or follow
/// the reported recovery for a registration that Meta AI has reset (DAT conventions, field reports).
/// So each press logs which screen was asked for, then whether the SDK opened it.
enum GlassesUpdateScreen: String, CaseIterable, Sendable {
    /// `Wearables.openDATGlassesAppUpdate()`: the glasses-side companion app.
    case glassesApp
    /// `Wearables.openFirmwareUpdate()`: the glasses' firmware.
    case firmware

    /// How one press ended. `failed` carries the SDK's error, as a case name only.
    enum Outcome: Equatable {
        /// The SDK handed off to Meta AI without throwing.
        case opened
        /// The SDK could not be configured, so nothing was asked of it.
        case sdkUnavailable
        case failed(SafeErrorSummary)

        var token: PrivacyToken {
            switch self {
            case .opened: return PrivacyToken("opened")
            case .sdkUnavailable: return PrivacyToken("sdkUnavailable")
            case .failed: return PrivacyToken("failed")
            }
        }
    }

    /// Logs the press itself, before anything else can fail, so a press shows up in a report
    /// even if the app is killed on its way to Meta AI.
    @discardableResult
    static func logPress(_ screen: GlassesUpdateScreen) -> PrivacyEvent {
        PrivacyLog.device(.glasses, .updateScreenPressed, state: PrivacyToken(screen.rawValue))
    }

    /// Logs how the press ended: `state` is the screen, `reason` the outcome, and `error` the
    /// SDK's error case when it threw.
    @discardableResult
    static func logOutcome(_ screen: GlassesUpdateScreen, _ outcome: Outcome) -> PrivacyEvent {
        var error: SafeErrorSummary?
        if case .failed(let summary) = outcome { error = summary }
        return PrivacyLog.device(.glasses, .updateScreenResult,
                                 state: PrivacyToken(screen.rawValue),
                                 reason: outcome.token,
                                 success: outcome == .opened,
                                 error: error)
    }
}
