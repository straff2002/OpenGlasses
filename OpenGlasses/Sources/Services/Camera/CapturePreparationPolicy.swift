import Foundation

/// Plan OD P4: starting the glasses camera while the wearer is still asking (pure).
///
/// "Talk about what I see" used to start the camera only once the question was sent, so a cold
/// camera's 15 seconds or more came after the wearer had stopped talking. The press now starts it,
/// and the photo itself is still taken when the question is sent: the picture is of what the
/// wearer was looking at by the end of the question, never of the moment they pressed.
enum CapturePreparationPolicy {

    /// How long a camera brought up for a photo may run with nobody taking one. Long enough for a
    /// long question, short enough that a press nobody followed up does not leave it running.
    static let unusedLimit: Duration = .seconds(45)

    /// What a photo asked for while its preparation is still running, or just after, does next.
    enum Next: Equatable {
        /// The camera is up: take the photo.
        case takePhoto
        /// Bring it up as any other photo does. The preparation may have lost to something this
        /// attempt will not meet: the glasses' microphone opening at the same moment, or a
        /// permission it was not allowed to ask for.
        case bringUp
        /// Trying again asks the glasses a question they have already answered.
        case fail
    }

    /// - Parameter failure: how the preparation ended, nil when the camera came up.
    static func next(after failure: Error?) -> Next {
        guard let failure else { return .takePhoto }
        if case CameraError.incompatible? = failure as? CameraError { return .fail }
        return .bringUp
    }

    /// Whether an unused camera is put away when its time is up or the conversation ends. Not
    /// while anything else wants the video, or a photo is being taken.
    static func putsAway(streamWanted: Bool, photosUnderWay: Int) -> Bool {
        !streamWanted && photosUnderWay == 0
    }
}
