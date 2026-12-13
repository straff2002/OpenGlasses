import Foundation
import UIKit

/// The still-image half of the privacy chokepoint.
///
/// `OutboundFrameRelay` solved this for camera-rate consumers: one blur pass, one subscription,
/// and a roster test that fails when someone taps the raw publisher instead. Still-image readers
/// had no equivalent. They each wrote the same five lines — take `CameraService.latestFrame`, fall
/// back to `capturePhoto()`, JPEG-encode, hand the bytes to a model or a file — and whether the
/// blur ran depended on whether that particular author remembered to call `filtered(_:for:)`.
/// Twenty-odd of them did not.
///
/// So the five lines live here instead, behind a call that cannot be made without naming a scope.
/// A reader asks for a still *for a purpose*; the purpose decides whether the blur runs; and a
/// purpose that must be filtered but cannot be (no filter wired, filtering suspended, Vision
/// failed) yields `.unavailable` rather than the source pixels. Fail-closed is the whole point:
/// the failure mode this replaces returned raw bystanders to a cloud model.
enum FilteredStillSource {
    /// Only the frame the camera stream already delivered. Never starts a capture.
    case cachedFrameOnly
    /// The cached frame if there is one, otherwise a fresh photo capture.
    case cachedFrameThenPhoto
    /// Always take a fresh photo, ignoring any cached frame.
    case photoOnly
}

/// A still that has been through the chokepoint and is safe to hand onward for its scope.
///
/// The scope travels with the pixels so a sink can log or assert what it received, and so a still
/// obtained for one purpose is not silently reused for a stricter one.
struct FilteredStill {
    let image: UIImage
    let scope: PrivacyFilterScope

    /// The bytes the still arrived as, when it arrived as bytes *and* the filter did not rewrite
    /// them. Present only on the unfiltered paths, where re-encoding a freshly captured JPEG would
    /// cost a decode, a re-encode and a generation of quality for nothing. Absent whenever the blur
    /// actually ran — those pixels exist only as an image.
    private let sourceData: Data?

    /// Pixel size of the still *before* the filter ran, when the provider knows it.
    ///
    /// Plan FF P1/PR4 needs the before-and-after pair to say honestly whether the privacy pass
    /// changed the picture a model is being asked to read fine print from. `CameraService` always
    /// fills it; a fake that constructs a still directly may leave it nil, and a report that says
    /// "unknown" is better than one that quietly reports the filtered size twice.
    let sourcePixelSize: CGSize?

    init(image: UIImage, scope: PrivacyFilterScope, sourceData: Data? = nil,
         sourcePixelSize: CGSize? = nil) {
        self.image = image
        self.scope = scope
        self.sourceData = sourceData
        self.sourcePixelSize = sourcePixelSize
    }

    /// JPEG bytes for the sink. Returns the original capture bytes when the filter was a no-op for
    /// this scope; otherwise encodes the filtered image.
    func jpegData(compressionQuality: CGFloat) -> Data? {
        if let sourceData { return sourceData }
        return image.jpegData(compressionQuality: compressionQuality)
    }
}

/// What a still reader gets back. `.unavailable` is a first-class answer, not an error case to be
/// papered over: "we could not filter this" and "here are the raw pixels" must never be the same
/// return value.
enum FilteredStillResult {
    case still(FilteredStill)
    case unavailable(Reason)

    enum Reason: String {
        /// No cached frame, and either no capture was requested or the capture failed.
        case noStill
        /// Plan FD P0. There *is* a cached picture, and it is no longer a current view — the stream
        /// is paused, stalled, stopped, or simply has not produced anything for longer than
        /// `CameraReadiness.evidenceMaxAge`. A reader asking for a still is about to answer a
        /// question about what is in front of the wearer now, and the previous room is a wrong
        /// answer rather than a partial one, so it is withheld like any other failure to prepare a
        /// picture. Distinct from `noStill` because the two say different things to the wearer:
        /// "the camera isn't giving me a picture" versus "the only picture I have is old".
        case noFreshView
        /// The scope requires filtering and the filter reports it cannot run right now —
        /// backgrounded, device locked, or Vision/Core Image failed on this frame.
        case filterUnavailable
        /// The scope requires filtering and no filter is wired to the provider at all. Fails
        /// closed on purpose: a wiring omission must not read as "nothing to filter".
        case filterNotWired

        /// Whether a reader may respond by taking a photo instead.
        ///
        /// Only the two "there is no usable picture to hand" reasons qualify. The filter reasons
        /// must not: a scope that could not be filtered will not become filterable because the
        /// pixels arrived by a different route, and retrying past a closed privacy gate is exactly
        /// what the gate exists to stop.
        var mayFallBackToCapture: Bool { self == .noStill || self == .noFreshView }
    }

    var still: FilteredStill? {
        if case .still(let still) = self { return still }
        return nil
    }

    var image: UIImage? { still?.image }

    func jpegData(compressionQuality: CGFloat) -> Data? {
        still?.jpegData(compressionQuality: compressionQuality)
    }

    /// A short, non-identifying phrase for a spoken or logged explanation. Deliberately says the
    /// picture could not be prepared rather than naming the blur — the wearer's question is
    /// whether to try again.
    var unavailableReason: Reason? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// The seam every still-image reader uses in place of `CameraService.latestFrame`.
///
/// `CameraService` is the production conformance. Tests fake it, which is the second reason this is
/// a protocol: a headless test cannot construct the shared camera (it reaches the Meta SDK), so
/// without a seam the rerouted paths would have no test at all.
@MainActor
protocol FilteredStillProviding: AnyObject {
    func filteredStill(for scope: PrivacyFilterScope,
                       source: FilteredStillSource) async -> FilteredStillResult

    /// What the wearer must do before the camera can work again, when the glasses refuse it: an
    /// update the glasses ask for, or a build they refuse. Nil when nothing is known to block it.
    /// A reader that gets `.unavailable` passes this on, so the model says what the wearer can do
    /// rather than "try again", which cannot help while the refusal stands.
    func cameraRefusalNotice() async -> String?
}

extension FilteredStillProviding {
    func cameraRefusalNotice() async -> String? { nil }

    /// The common case: whatever the stream last delivered, filtered for `scope`.
    func filteredStill(for scope: PrivacyFilterScope) async -> FilteredStillResult {
        await filteredStill(for: scope, source: .cachedFrameOnly)
    }
}

/// The blur pass as a seam, for the one consumer that already holds its own pixels.
///
/// `DwellCaptureService` receives frames from the raw publisher (its saliency pass needs them) and
/// then writes a crop to the Photos library, which is an egress by any reading. It cannot ask a
/// provider for a still — it has one — so it takes the filter itself, through a protocol for the
/// same testability reason as above.
@MainActor
protocol StillImageFiltering: AnyObject {
    /// Blur for `scope`, or `nil` when the scope requires filtering and it could not be done.
    func filteredOrUnavailable(_ image: UIImage, for scope: PrivacyFilterScope) -> UIImage?
}

extension UIImage {
    /// Size in *pixels*, not points. `UIImage.size` is points and would report a 3024×4032 capture
    /// as 1008×1344 on a 3× device — the wrong number to put in a report about whether a model can
    /// resolve 8-point print.
    var pixelSize: CGSize {
        guard let cg = cgImage else { return CGSize(width: size.width * scale,
                                                    height: size.height * scale) }
        return CGSize(width: cg.width, height: cg.height)
    }
}
