import Foundation

enum LiveCameraFailureInstruction {
    /// Real images remain the authority even if camera availability changes after setup.
    static func unavailable(_ absence: LiveCameraAbsence) -> String {
        let received = absence.isMidSession
            ? "You are not receiving camera images now. Images from earlier in the session do not show what is in front of the user now."
            : "You have not received any camera images."
        #if AVENKIN_PHONE_ONLY
        let audioLink = "A Bluetooth connection"
        #else
        let audioLink = "A glasses audio or Bluetooth connection"
        #endif
        return """


        VISION:
        \(received) \(absence.modelSentence)
        \(audioLink) does not mean the camera is working.
        Do not claim the camera is still connecting or promise that waiting will fix it.
        If images arrive later, analyze those actual images when asked to look.
        Never guess what the user is looking at without an image.
        """
    }

    /// A failed camera start, with the camera service's notice when it gave one.
    static func unavailable(reason: String?) -> String {
        unavailable(reason.map { LiveCameraAbsence.startFailed(notice: $0) } ?? .startFailedWithoutNotice)
    }
}
