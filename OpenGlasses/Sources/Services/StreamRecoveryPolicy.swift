import Foundation
#if !AVENKIN_PHONE_ONLY
import MWDATCore
#endif
#if !AVENKIN_PHONE_ONLY
import MWDATCamera
#endif
/// Plan BR P2 — tiered camera-stream recovery + DAT compatibility messaging (pure).
///
/// Stall recovery previously tore down the whole `DeviceSession` every time. The session
/// is the expensive, slow-to-restart half (BT connection + permission state); the `Camera`
/// capability is cheap. Policy: rebuild the camera on the retained session first, and only
/// escalate to a full session reset when camera-level rebuilds keep failing. (DAT 0.9+ has
/// no `removeCamera` — a rebuild is `Camera.stop()` + `addCamera(config:)` on the live
/// session; if that throws, the caller escalates.)
enum StreamRecoveryPolicy {
    enum Action: Equatable {
        /// Stop + re-add the Stream; keep the DeviceSession.
        case rebuildStream
        /// Tear down and recreate the DeviceSession too.
        case resetSession
    }

    /// Consecutive failed recoveries (0 on the first attempt after healthy streaming).
    static func action(consecutiveFailures: Int) -> Action {
        consecutiveFailures < 2 ? .rebuildStream : .resetSession
    }

    /// The longest healthy cold start observed on device — ~15–18 s of `.stopped` /
    /// `.waitingForDevice` churn before the stream reaches `.streaming`.
    static let observedColdStart: TimeInterval = 18

    /// How long one warmup attempt gives the stream to reach `.streaming`.
    ///
    /// Every attempt gets the full window, including the first. A shortened first attempt looks
    /// like it makes a broken camera fail faster, but it sits *below* `observedColdStart`, so what
    /// it actually does is make every HEALTHY cold start fail attempt one, tear the stream down,
    /// sleep and rebuild — a slow start turned into a much slower one. Failing a dead start fast
    /// is `CameraErrorPolicy.abortsWarmup`'s job, which does it in a second or two without
    /// guessing from the clock.
    static let warmupTimeout: TimeInterval = 20

    /// Delay before reconnect attempt `attempt` (0-based) after a stream we still wanted
    /// dropped to `.stopped`. `nil` once the budget is spent.
    ///
    /// The shape is earned by what is on the other end: a glasses wake plus a Bluetooth
    /// handshake can take most of a minute, so the ladder stays cheap and fast while the drop
    /// might be a hiccup, then settles to a slow poll rather than hammering a radio that is
    /// busy re-associating. It stops at ~90 s because past that the glasses are off, out of
    /// range or flat — none of which more retries fix, and all of which deserve to be said.
    static func reconnectDelay(attempt: Int) -> TimeInterval? {
        switch attempt {
        case ..<0: return nil
        case 0..<3: return 1.5     // a hiccup: back before the wearer notices
        case 3..<6: return 3
        case 6..<21: return 5      // a wake + handshake: poll, don't hammer
        default: return nil        // ~88 s spent; this is not coming back on its own
        }
    }

    /// Total wall-clock the reconnect ladder is allowed. Derived from the cadence rather than
    /// asserted, so the two can never drift apart.
    static var reconnectBudget: TimeInterval {
        var total: TimeInterval = 0
        var attempt = 0
        while let delay = reconnectDelay(attempt: attempt) {
            total += delay
            attempt += 1
        }
        return total
    }

    /// Said once when the ladder gives up. The earlier notice promised a reconnect; this one has
    /// to retract that promise, or the wearer keeps waiting on a camera that stopped trying.
    static let reconnectGaveUpNotice =
        String(localized: "Camera didn't come back. Check the glasses are on and charged, then start the camera again.")

    /// Whether a frame-flow stall should trigger recovery at all, given the stream's
    /// current state. `.paused` is the temple-tap system hold: frames stopping is the
    /// EXPECTED behavior, there is no app-callable resume, and tearing the stream down
    /// collapses the media channel the tap would otherwise resume. Recovery must wait
    /// it out, not "fix" it.
    #if !AVENKIN_PHONE_ONLY
    static func shouldRecoverFromStall(state: StreamState?) -> Bool {
        state != .paused
    }
    #endif
}

/// Paces stall recoveries whose rebuilt stream never delivered a frame (pure).
///
/// Device-traced 2026-09-25: fourteen `rebuildStream` recoveries in a row, about 9 s apart, none
/// of which ever got a frame through. Each rebuild restarts a ~7 s warmup, so rebuilding again
/// the moment the new stream goes quiet just repeats the same failure. A recovery that does get
/// a frame through clears the count. One that does not makes the next attempt wait longer, and
/// after two of those it stops asking for the tier that is failing.
enum StallRecoveryBackoff {

    enum Decision: Equatable {
        /// Rebuild the stream after waiting `delay` seconds. `stepDownTier` asks for the next
        /// resolution down (see `steppedDown(resolution:)`).
        case rebuild(delay: TimeInterval, stepDownTier: Bool)
        /// Stop streaming and say so. More rebuilds will not fix this.
        case giveUp
    }

    /// Frameless recoveries after which the next attempt asks for a lower tier.
    static let stepDownAfter = 2

    /// Frameless recoveries after which recovery stops. With the delays below that is roughly
    /// 75 s of waiting on top of six warmups: long enough to ride out a glasses link that is
    /// re-associating, short enough that the wearer is told rather than left watching "Connecting…".
    static let maxFramelessRecoveries = 6

    /// Longest wait between attempts.
    static let maxDelay: TimeInterval = 30

    /// `framelessRecoveries` counts the recoveries since the last fresh picture, so the first
    /// stall after healthy streaming arrives here as 0 and rebuilds at once, as it always has.
    static func decision(framelessRecoveries: Int) -> Decision {
        guard framelessRecoveries < maxFramelessRecoveries else { return .giveUp }
        return .rebuild(delay: delay(framelessRecoveries: framelessRecoveries),
                        stepDownTier: framelessRecoveries >= stepDownAfter)
    }

    /// 0, 3, 6, 12, 24, then capped at 30 s.
    static func delay(framelessRecoveries: Int) -> TimeInterval {
        guard framelessRecoveries > 0 else { return 0 }
        let doubled = 3 * pow(2, Double(min(framelessRecoveries, 16) - 1))
        return min(doubled, maxDelay)
    }

    /// The tier to ask for once the current one has failed repeatedly. High steps down to medium.
    /// Medium stays where it is, because below medium the stream can move onto the Bluetooth
    /// radio and starve the glasses mic (see `StreamConfigPolicy`). An unrecognised setting reads
    /// as high, the same way `MetaCameraBackend` maps it.
    static func steppedDown(resolution: String) -> String {
        resolution == "low" ? "low" : "medium"
    }

    /// Said once when recovery gives up.
    static let gaveUpNotice =
        String(localized: "The glasses camera kept reconnecting without sending video, so it has stopped. Start the camera again to retry.")
}

/// Chooses the effective stream configuration for a capture session (pure).
///
/// Device-traced: at low resolution the video stream can ride the *Bluetooth* radio
/// instead of WiFi, starving the concurrent HFP/LE voice link — the glasses mic goes
/// silent while frames keep flowing. Medium and above keep video on the WiFi transport.
/// So when continuous streaming will run alongside glasses-mic audio (live voice modes),
/// the configured "low" tier is floored to "medium"; discrete photo sessions keep the
/// user's setting untouched.
enum StreamConfigPolicy {
    static func effectiveResolution(requested: String, concurrentGlassesVoice: Bool) -> String {
        if concurrentGlassesVoice && requested == "low" { return "medium" }
        return requested
    }

    /// Encoded frame size each `StreamingResolution` tier delivers, keyed by the same
    /// resolution string `Config.cameraResolution` stores. Used to preview the derived encode
    /// bitrate in Settings before a stream exists; the recorder itself measures real frames.
    /// Unknown strings fall through to `.high`, matching how `CameraService` maps them.
    ///
    /// **This table is a preview, not the truth.** These numbers were written down from the
    /// SDK's documented tiers; what a tier actually resolves to on a given SDK and device is
    /// `StreamingResolution.videoFrameSize`, which `MetaCameraBackend` now logs for all three
    /// tiers at capability creation (`tierResolved`), and the decoded frame's own dimensions are
    /// logged on top of that. Read the log before trusting this table (EO P1).
    static func encodedSize(for resolution: String) -> (width: Int, height: Int) {
        switch resolution {
        case "low": return (360, 640)
        case "medium": return (504, 896)
        default: return (720, 1280)
        }
    }
}

/// Maps DAT compatibility signals to actionable user copy — an outdated Meta AI app or
/// glasses firmware otherwise presents as a mystery connection failure.
enum DATCompatibilityMessage {
    /// Shared by the two "this build is too old" signals — `Compatibility.sdkUpdateRequired` and
    /// DAT 1.0's `DeviceSessionError.insufficientSDKVersion` — so they read the same.
    static let appUpdateRequired =
        String(localized: "This version of Avenkin is too old for your glasses — update Avenkin from the App Store.")

    #if !AVENKIN_PHONE_ONLY
    static func message(for error: DeviceSessionError) -> String? {
        switch error {
        case .datAppOnTheGlassesUpdateRequired:
            // Device-traced 2026-08-23: this used to say "open the Meta AI app and install the
            // pending update", and Meta AI showed no pending update — because the glasses-side DAT
            // app is a different artefact from the phone app and the firmware. Point at the screen
            // that actually opens it (Settings → Devices & Privacy → Glasses → Update Glasses App, which
            // deep-links via the SDK) rather than sending the user hunting.
            return String(localized: "The glasses' companion app needs updating — Settings › Devices & Privacy › Glasses › Update Glasses App.")
        case .insufficientSDKVersion:
            // DAT 1.0, terminal: the glasses need an app built against a newer SDK. Nothing on
            // the glasses or in Meta AI fixes this — only an OpenGlasses update does.
            return appUpdateRequired
        default:
            // Includes `.dwaOutOfStuRange`, deliberately: it is a nonblocking warning, and a
            // notice here is read by the retry loop as a refusal. See `advisory(for:)`.
            return nil
        }
    }
    #endif

    /// DAT 1.0: session errors that are advisories, not failures. The SDK documents
    /// `.dwaOutOfStuRange` as a nonblocking compatibility warning — the session continues — so it
    /// must never be recorded as the reason a start failed, nor stop a retry.
    #if !AVENKIN_PHONE_ONLY
    static func isAdvisory(_ error: DeviceSessionError) -> Bool {
        if case .dwaOutOfStuRange = error { return true }
        return false
    }
    #endif

    /// Gentle copy for an advisory, or nil when the error is not one. Log-level only: the session
    /// works, so this is a suggestion to update when convenient, never an announcement.
    #if !AVENKIN_PHONE_ONLY
    static func advisory(for error: DeviceSessionError) -> String? {
        guard isAdvisory(error) else { return nil }
        return String(localized: "A newer Avenkin may work better with these glasses — update from the App Store when convenient.")
    }
    #endif

    /// DAT 1.0: the one session error that says the glasses refuse this build. Terminal for the
    /// process: nothing on the glasses or in Meta AI changes it, so `SDKRefusalLatch` stops every
    /// later camera start from asking again.
    #if !AVENKIN_PHONE_ONLY
    static func isSDKRefusal(_ error: DeviceSessionError) -> Bool {
        if case .insufficientSDKVersion = error { return true }
        return false
    }
    #endif

    /// The same question of an error whose type has been lost on the way up: what a failed
    /// session attempt threw, which is the session's own error when the glasses gave one.
    #if !AVENKIN_PHONE_ONLY
    static func isSDKRefusal(_ error: Error) -> Bool {
        (error as? DeviceSessionError).map { isSDKRefusal($0) } ?? false
    }
    #else
    static func isSDKRefusal(_ error: Error) -> Bool {
        false
    }
    #endif

    /// What the glasses' own compatibility reading asks the wearer to do, or nil when it asks
    /// nothing. Read at link time through `CompatibilityNoticePolicy` (Plan HX P1).
    static func message(for compatibility: GlassesCompatibility) -> String? {
        switch compatibility {
        case .deviceUpdateRequired:
            #if AVENKIN_PHONE_ONLY
            return GlassesSupportPolicy.unavailableReason()
            #else
            return String(localized: "Your glasses need a firmware update — open the Meta AI app to update them.")
            #endif
        case .sdkUpdateRequired:
            return appUpdateRequired
        case .compatible, .undefined:
            return nil
        }
    }

    /// The SDK's own value, read the same way: mapped where every other device state is, then
    /// worded above, so there is one sentence per requirement whichever type arrives.
    #if !AVENKIN_PHONE_ONLY
    static func message(for compatibility: Compatibility) -> String? {
        message(for: WearablesGlassesLinkSource.map(compatibility))
    }
    #endif
}
