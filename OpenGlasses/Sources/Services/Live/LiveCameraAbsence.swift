import Foundation

/// Why a live session has no pictures.
///
/// One answer for the two who need it: the model, which is told so it can say the reason rather
/// than "the camera is not active", and the wearer, whom the app tells itself.
enum LiveCameraAbsence: Equatable, Sendable {
    /// Audio-Only Mode is on, so the session never asks for the camera.
    case audioOnlyMode
    /// The live model the wearer chose takes no pictures.
    case modelTakesNoPictures
    /// The camera did not start, and the camera service said why in words written for the wearer.
    case startFailed(notice: String)
    /// The camera did not start and nothing said why.
    case startFailedWithoutNotice
    /// The camera was sending pictures and is paused.
    case paused
    /// The camera was sending pictures and they have stopped.
    case stopped
    /// The app is not in front, so faces cannot be blurred and no picture is sent (Plan OT).
    case pausedForFaceBlur
    /// The camera stopped while the app was not in front, and starts again when it is opened.
    case stoppedWhileAway

    /// The reason that holds now. A setting or a model that rules the camera out is said before
    /// anything the camera itself reports, because no camera start would change it.
    static func current(modelTakesPictures: Bool, audioOnly: Bool, hadPictures: Bool,
                        phase: CameraReadiness.Phase?, notice: String?,
                        locked: LockedSessionPolicy.Cause? = nil) -> LiveCameraAbsence {
        if !modelTakesPictures { return .modelTakesNoPictures }
        if audioOnly { return .audioOnlyMode }
        if hadPictures, let locked { return locked.absence }
        if hadPictures { return phase == .paused ? .paused : .stopped }
        if let notice, !notice.isEmpty { return .startFailed(notice: notice) }
        return .startFailedWithoutNotice
    }

    /// Whether the session had pictures before this.
    var isMidSession: Bool {
        switch self {
        case .paused, .stopped, .pausedForFaceBlur, .stoppedWhileAway: return true
        case .audioOnlyMode, .modelTakesNoPictures, .startFailed, .startFailedWithoutNotice: return false
        }
    }

    /// Whether something went wrong, as opposed to a setting doing what it says.
    var isFailure: Bool {
        switch self {
        case .audioOnlyMode, .modelTakesNoPictures: return false
        case .startFailed, .startFailedWithoutNotice, .paused, .stopped, .pausedForFaceBlur,
             .stoppedWhileAway: return true
        }
    }

    /// Whether pictures arriving make this untrue. A camera running for something else changes
    /// nothing for a session that was never going to use it.
    var endsWhenPicturesArrive: Bool { isFailure }

    /// What the wearer is told: that there are no pictures, and what to do where there is something
    /// to do. The camera service's own notice is passed on as it is.
    var wearerLine: String {
        switch self {
        case .audioOnlyMode:
            let devices = SettingsHub.path(to: .devices)
            let screen = String(localized: "Hardware & Privacy")
            return String(localized: "Audio-Only Mode is on, so I can't see. Turn it off in Settings, under \(devices), then \(screen).")
        case .modelTakesNoPictures:
            return String(localized: "This live model doesn't take pictures, so I can't see. Choose one that does to use the camera.")
        case .startFailed(let notice):
            return notice
        case .startFailedWithoutNotice:
            return String(localized: "The camera couldn't start. Check the camera status in the app, then try again.")
        case .paused:
            #if AVENKIN_PHONE_ONLY
            return String(localized: "The camera is paused, so I can't see.")
            #else
            return String(localized: "The camera is paused. Put the glasses on, or check they aren't folded.")
            #endif
        case .stopped:
            return String(localized: "The camera stopped, so I can't see. Start the camera again in the app.")
        case .pausedForFaceBlur:
            return String(localized: "The pictures are paused, because faces can't be blurred while the app isn't open on screen. We can keep talking. Open the app to start them again.")
        case .stoppedWhileAway:
            return String(localized: "The camera stopped, so I can't see. We can keep talking. Open the app to start it again.")
        }
    }

    /// What the model is told, for its instructions. English like the rest of the instructions,
    /// carrying the wearer's line in the wearer's language for the model to say.
    var modelSentence: String {
        switch self {
        case .audioOnlyMode, .modelTakesNoPictures:
            return "This session has no camera. If the user asks you to look at something, tell them: \(wearerLine)"
        case .startFailed(let notice):
            return "Camera startup failed. Tell the user: \(notice)"
        case .startFailedWithoutNotice:
            return "The camera did not start. No camera images are available. Tell the user to check the camera status in the app."
        case .paused, .stopped:
            return "Camera images have stopped arriving. If the user asks you to look at something, tell them: \(wearerLine)"
        case .pausedForFaceBlur:
            return "Camera images are paused: the phone is locked or the app is not in front, and faces cannot be blurred then. If the user asks you to look at something, tell them: \(wearerLine)"
        case .stoppedWhileAway:
            return "The camera stopped while the phone was locked or the app was not in front. If the user asks you to look at something, tell them: \(wearerLine)"
        }
    }
}

/// When a session that had pictures counts as having lost them.
///
/// The camera backend repairs short gaps itself, and each change of answer costs the model a new
/// set of instructions, so a gap has to last before it counts. A picture that arrives ends it.
struct LiveCameraWatch: Equatable {
    static let settle: TimeInterval = 3

    private var gapStartedAt: Date?

    mutating func notePicture() {
        if gapStartedAt != nil { gapStartedAt = nil }
    }

    /// Whether the pictures are gone, from what the camera reports now. `nil` is a camera nobody
    /// can ask about, which is never read as a loss.
    mutating func hasLostPictures(phase: CameraReadiness.Phase?, now: Date) -> Bool {
        guard let phase, Self.isGap(phase) else {
            gapStartedAt = nil
            return false
        }
        let start = gapStartedAt ?? now
        gapStartedAt = start
        return now.timeIntervalSince(start) >= Self.settle
    }

    /// Connecting and waiting for the first picture are a camera on its way, not a loss.
    static func isGap(_ phase: CameraReadiness.Phase) -> Bool {
        switch phase {
        case .stopped, .stopping, .paused, .framesUnavailable, .decodingStalled: return true
        case .connecting, .awaitingFirstFrame, .ready: return false
        }
    }
}

/// Whether the model's instructions are due a refresh because the camera changed.
///
/// They are, once, when what the model was last told about pictures, or about why there are none, is
/// no longer so. It waits for a connected session with nobody speaking and no tool running: a
/// refresh is never worth cutting into a turn for.
enum LiveInstructionRefreshPolicy {
    static func isDue(toldItHasPictures: Bool, hasPictures: Bool, sessionActive: Bool,
                      connectionReady: Bool, busy: Bool, reasonChanged: Bool = false) -> Bool {
        (toldItHasPictures != hasPictures || (!hasPictures && reasonChanged)) && sessionActive && connectionReady && !busy
    }
}
