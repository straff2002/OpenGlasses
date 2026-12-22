import Foundation
#if !AVENKIN_PHONE_ONLY
import MWDATCamera
#endif
#if !AVENKIN_PHONE_ONLY
import MWDATCore
#endif
/// Pure mapping from the DAT SDK's typed camera `StreamError` (unified `DatError` model) to a
/// user-facing message and a capture-recovery decision.
///
/// Replaces fragile `String(describing:).contains(...)` matching with the typed enum, and decides
/// whether a *pending photo capture* should be abandoned immediately when an error arrives — so a
/// terminal condition (hinges closed, thermal/battery shutdown, device gone) falls back to the latest
/// video frame at once instead of hanging on the capture timeout. Pure and fully unit-testable.
enum CameraErrorPolicy {

    /// A short, user-facing message for a typed camera stream error.
    #if !AVENKIN_PHONE_ONLY
    static func message(for error: StreamError) -> String {
        switch error {
        case .hingesClosed:
            return String(localized: "Glasses hinges are closed — open them to use the camera.")
        case .thermalHot:
            return String(localized: "Glasses are too hot — let them cool down.")
        case .batteryLow:
            return String(localized: "Glasses battery is too low — charge them to use the camera.")
        case .peakPowerLimit:
            return String(localized: "Glasses hit a power limit — try again in a moment.")
        case .permissionDenied:
            return String(localized: "Camera permission is required.")
        case .deviceNotConnected:
            return String(localized: "Glasses disconnected — check the Bluetooth connection.")
        case .deviceNotFound:
            return String(localized: "Glasses not found — check that they're connected.")
        case .timeout:
            return String(localized: "The glasses camera timed out — try again.")
        case .videoStreamingError:
            return String(localized: "Glasses video streaming hit an error — try again.")
        case .audioStreamingError:
            return String(localized: "Glasses audio streaming hit an error — try again.")
        case .internalError:
            return String(localized: "The glasses camera hit an internal error — try again.")
        case .photoCaptureFailed:
            return String(localized: "The glasses couldn't take that photo — try again.")
        case .localNetworkPermissionDenied:
            // DAT 1.2.0: glasses video rides Wi-Fi, which iOS puts behind Local Network. Before
            // this case existed the same failure read as "glasses disconnected".
            return String(localized: "Glasses video needs Local Network access. Turn it on for Avenkin in Settings › Privacy & Security › Local Network.",
                          comment: "The glasses camera could not stream over Wi-Fi because the app's Local Network permission is off.")
        @unknown default:
            return error.errorDescription ?? String(localized: "The glasses camera hit an error.")
        }
    }

    /// The error's case for the debug log, which never carries the SDK's own words.
    static func token(for error: StreamError) -> String {
        switch error {
        case .hingesClosed: return "hingesClosed"
        case .thermalHot: return "thermalHot"
        case .batteryLow: return "batteryLow"
        case .peakPowerLimit: return "peakPowerLimit"
        case .permissionDenied: return "permissionDenied"
        case .deviceNotConnected: return "deviceNotConnected"
        case .deviceNotFound: return "deviceNotFound"
        case .timeout: return "timeout"
        case .videoStreamingError: return "videoStreamingError"
        case .audioStreamingError: return "audioStreamingError"
        case .internalError: return "internalError"
        case .photoCaptureFailed: return "photoCaptureFailed"
        case .localNetworkPermissionDenied: return "localNetworkPermissionDenied"
        @unknown default: return "unknown"
        }
    }
    #endif

    /// Whether a pending photo capture should be abandoned (fall back to the latest frame / fail)
    /// the moment this error arrives, rather than waiting for the capture timeout. `true` for
    /// terminal conditions where the photo will not arrive; `false` for transient errors where the
    /// capture (or the existing timeout backstop) may still resolve.
    #if !AVENKIN_PHONE_ONLY
    static func abortsCapture(_ error: StreamError) -> Bool {
        switch error {
        case .hingesClosed, .timeout, .thermalHot, .peakPowerLimit, .batteryLow,
             .permissionDenied, .deviceNotConnected, .deviceNotFound, .photoCaptureFailed,
             .localNetworkPermissionDenied:
            // .photoCaptureFailed (0.9.0, replaces the never-emitted CaptureError) is the
            // device saying THIS capture is dead — fall back to the latest frame now.
            return true
        case .internalError, .videoStreamingError,
             // DAT 1.0; only reachable with camera audio enabled, which we never request (it is
             // [Experimental]). Audio failing says nothing about the photo.
             .audioStreamingError:
            return false
        @unknown default:
            return false
        }
    }
    #endif

    /// Whether a *warmup wait* (waiting for the stream to reach `.streaming`) should abort now
    /// rather than keep nudging `start()` until the timeout.
    ///
    /// Deliberately the inverse of `abortsCapture` for these two: a pending capture may still be
    /// rescued by its own timeout backstop, but these errors mean `start()` itself already failed,
    /// and every further nudge just replays the same cycle (field log: waiting → starting →
    /// stopping → error, three times, then a 20 s timeout that was never going to be reached).
    /// The stream has to be rebuilt, which only the caller can do.
    ///
    /// The terminal conditions (`hingesClosed`, thermal, battery, device gone) are *not* listed:
    /// whether they also arrive transiently during the ~15–18 s cold-start churn is unverified, and
    /// an over-eager abort would break exactly the healthy slow start the full timeout protects.
    /// They are still bounded by the timeout, as they are today.
    #if !AVENKIN_PHONE_ONLY
    static func abortsWarmup(_ error: StreamError) -> Bool {
        switch error {
        case .internalError, .videoStreamingError:
            return true
        default:
            return false
        }
    }
    #endif

    // MARK: - Retrying (Plan FD P1)

    /// Whether a bounded retry of the *stream* — another start, another rebuild, the next rung of
    /// the reconnect ladder — can succeed, given what the SDK last said went wrong.
    ///
    /// The reconnect ladder used to ask only "does anybody still want the stream", and so it spent
    /// its full ~88 s budget on failures that the first attempt had already settled: a permission
    /// the wearer revoked in the Meta AI app, a companion app that needs updating, glasses too hot
    /// to run the camera, hinges closed. None of those is a link hiccup, and retrying them is both
    /// useless and silent — the wearer waits out a minute and a half of "reconnecting" to be told
    /// nothing they could have acted on ninety seconds earlier.
    enum RetryDisposition: Equatable {
        /// A transient startup or link failure: the ladder may climb.
        case retryWithBackoff
        /// Retrying cannot succeed until something outside the app changes. `notice` is the copy
        /// that says what — written to be shown to the wearer as-is.
        case stopRetrying(notice: String)
    }

    /// Classify a camera stream error.
    ///
    /// The copy is reused from `message(for:)` rather than written twice, so a failure that stops
    /// the ladder says exactly what the same failure says anywhere else in the app.
    #if !AVENKIN_PHONE_ONLY
    static func retryDisposition(for error: StreamError) -> RetryDisposition {
        switch error {
        case .permissionDenied,
             // Since 0.9.0 this also fires on a doff, so it covers both physical causes: the
             // glasses are folded, or they are off the wearer's face. Either way the camera is
             // off because a person put it that way, and the fix is theirs to make.
             .hingesClosed,
             // Device conditions. The glasses have switched the camera off to protect themselves;
             // a retry every 1.5 s neither cools them down nor charges them.
             .thermalHot, .peakPowerLimit, .batteryLow,
             // DAT 1.2.0: a permission only the wearer can turn back on, in iOS Settings.
             .localNetworkPermissionDenied:
            return .stopRetrying(notice: message(for: error))
        case .timeout, .videoStreamingError, .audioStreamingError, .internalError,
             // Deliberately transient: the link flapping is the ordinary case the ladder exists
             // for — glasses waking, a Bluetooth handshake, a walk out of range and back.
             .deviceNotConnected, .deviceNotFound:
            return .retryWithBackoff
        case .photoCaptureFailed:
            // Says nothing about the stream: one capture failed and the stream is still up. Never
            // a reason to stop a reconnect that is about something else.
            return .retryWithBackoff
        @unknown default:
            return .retryWithBackoff
        }
    }
    #endif

    /// Classify a device-session error. Compatibility refusals arrive here, not on the camera
    /// stream's error publisher.
    #if !AVENKIN_PHONE_ONLY
    static func retryDisposition(for error: DeviceSessionError) -> RetryDisposition {
        switch error {
        case .dwaUnavailable:
            return .stopRetrying(notice: DeviceSessionFailureReason.developerAppUnavailable.notice)
        case .deviceNotWorn:
            // DAT 1.2.0. The same physical cause as `hingesClosed` on a doff: the camera is off
            // because the glasses are off, and putting them on is the wearer's to do.
            return .stopRetrying(notice: DeviceSessionFailureReason.deviceNotWorn.notice)
        case .datAppOnTheGlassesUpdateRequired,
             // DAT 1.0: terminal — the glasses refuse an app built against this SDK. Only a newer
             // OpenGlasses build fixes it, so the notice says to update the app.
             .insufficientSDKVersion:
            return .stopRetrying(notice: DATCompatibilityMessage.message(for: error)
                                 ?? error.localizedDescription)
        case .thermalCritical, .thermalEmergency, .peakPowerShutdown, .batteryCritical:
            return .stopRetrying(notice: deviceConditionNotice)
        case .notRegistered:
            // DAT 1.1.0: `createSession` refuses an app Meta AI has not registered (or has just
            // unregistered, which now also stops every session). Waiting changes nothing; only
            // connecting again in the app does.
            return .stopRetrying(notice: String(localized: "Connect your glasses first."))
        case .dwaOutOfStuRange:
            // DAT 1.0: a nonblocking compatibility warning, not a failure — the session carries
            // on. Nothing to retry, and certainly nothing to stop for.
            return .retryWithBackoff
        default:
            // Everything else is a window that closes: a link mid-wake (`noEligibleDevice`), a
            // session still tearing down on the glasses (`sessionAlreadyExists`), a capability not
            // yet freed (`capabilityAlreadyActive`). Waiting is exactly the right response.
            return .retryWithBackoff
        }
    }
    #endif

    /// Shared copy for the device-level power/thermal refusals, which carry no per-case message of
    /// their own.
    static let deviceConditionNotice =
        String(localized: "The glasses stopped the camera to protect themselves — let them cool down or charge them, then start the camera again.")
}
