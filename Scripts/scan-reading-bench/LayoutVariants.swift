import CoreGraphics
import Foundation
import Vision

// Plan MA P7: variants of the app's layout reading, measured on the Mac by this bench and by
// `RETRIEVAL_EVAL_SCAN=layout-candidate`. The three changes the 2026-12-19 measurement recommended
// (the smallest text at 0.005, a list item from its content, no list written inside a table) are
// the app's since the switch (`VisionLayoutPageReader`, `RecognisedLayout`), so the mapping is the
// app's own, called directly; only what the app doesn't do is here.

/// Plan MA P7 variants of the app's layout reading, measured here and nowhere in the app.
enum LayoutVariants {
    /// The app's document reading and mapping (`VisionLayoutPageReader.documentReading` and
    /// `.layout`), with the smallest text set to `minimumTextHeight`, a share of the image's height
    /// (nil: Vision's default, 1/32). Also returns the container's whole transcript, the most any
    /// mapping could write. Nil when the reading fails.
    static func documentLayout(of image: CGImage, minimumTextHeight: Float?) async -> (layout: RecognisedLayout, container: String)? {
        guard let observations = await VisionLayoutPageReader.documentReading(of: image, minimumTextHeightFraction: minimumTextHeight) else {
            return nil
        }
        let container = observations.map { $0.document.text.transcript + "\n" }.joined()
        return (VisionLayoutPageReader.layout(of: observations, image: image), container)
    }

    /// The layout with every region whose mean word confidence is under `floor` left out, as
    /// `OCRService` leaves out a line under 0.3. Left empty, the reader falls back to the line reading.
    static func dropping(_ layout: RecognisedLayout, under floor: Float) -> RecognisedLayout {
        RecognisedLayout(blocks: layout.blocks.filter { $0.words.isEmpty || $0.confidence >= floor })
    }
}
