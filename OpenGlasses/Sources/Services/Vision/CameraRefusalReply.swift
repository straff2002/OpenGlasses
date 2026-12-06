import Foundation

/// The reply a camera tool gives when it has no picture to work from.
///
/// Most of these replies end "try again", which is right for a glasses link that blinked and wrong
/// while the glasses are refusing the camera: a field report (build 821) had every start refused
/// with an update required, and each tool still asked the wearer to point the camera and retry.
/// The spoken update notice is said once per launch, so when a refusal stands (see
/// `FilteredStillProviding.cameraRefusalNotice()`) the tool gives the model the refusal and its
/// fix in place of its own advice. With none standing the tool's own reply is returned unchanged.
enum CameraRefusalReply {
    static func reply(_ plain: String, refusal: String?) -> String {
        guard let refusal, !refusal.isEmpty else { return plain }
        return "The glasses are refusing the camera, so there is no picture. \(refusal) "
            + "Tell the user this fix in your own words. Asking them to try again will not help until it is done."
    }
}
