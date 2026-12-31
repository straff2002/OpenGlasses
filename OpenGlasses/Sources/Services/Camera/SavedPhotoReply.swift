import Foundation
import Photos

/// What "take a photo and save it" is answered with. No model is asked: the reply is what happened
/// to the photo, and it never says a photo was saved that Photos doesn't have.
enum SavedPhotoReply {

    static func line(for save: PhotoLibrarySaveResult) -> String {
        switch save {
        case .saved:
            return String(localized: "Photo saved.", comment: "Spoken after the wearer asked for a photo to be taken and saved.")
        case .notPermitted(.notDetermined):
            return String(localized: "I took the photo. To save it, allow access to Photos on your phone.",
                          comment: "Spoken while the iPhone is asking, for the first time, whether the app may use Photos.")
        case .notPermitted:
            return String(localized: "I took the photo, but I can't save it without access to Photos. You can allow it in the iPhone's Settings.",
                          comment: "Spoken when the wearer has turned off the app's access to Photos.")
        case .failed:
            return String(localized: "I took the photo, but it couldn't be saved.")
        }
    }

    /// The whole reply: what happened to the photo, then what happened to it on an open job.
    static func reply(for save: PhotoLibrarySaveResult, jobLine: String?) -> String {
        [line(for: save), jobLine].compactMap { $0 }.joined(separator: " ")
    }
}
