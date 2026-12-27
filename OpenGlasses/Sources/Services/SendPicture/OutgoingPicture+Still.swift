import Foundation
import UIKit

extension OutgoingPicture {
    /// Enough to read a screen or a label, and small enough for one call on a phone connection.
    static let limits = LLMImagePreparer.Limits(maxLongEdge: 1568, maxBytes: 700_000,
                                                qualitySteps: [0.8, 0.65, 0.5, 0.35, 0.25, 0.2])

    /// Made only from a still that has been through the blur, and always encoded again here, so
    /// nothing the camera wrote beside the pixels (a place, a device) goes with it. nil when the still
    /// can't be made small enough, or is too small to show anything.
    init?(still: FilteredStill, note: String?, sentAt: Date, id: UUID = UUID()) {
        // The pixels, never `still.jpegData`, which may hand back the camera's own file.
        guard let encoded = still.image.jpegData(compressionQuality: 0.9),
              !LLMImagePreparer.isDegenerate(encoded) else { return nil }
        let prepared = LLMImagePreparer.prepared(encoded, limits: Self.limits)
        guard prepared.count <= Self.limits.maxBytes else { return nil }
        self.init(jpeg: prepared, note: note, sentAt: sentAt, id: id)
    }
}
