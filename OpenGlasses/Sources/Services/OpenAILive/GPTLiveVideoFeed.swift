import Combine
import Foundation
import UIKit

/// The glasses' frames for a GPT-Live video track, paced and scaled (Plan OQ).
///
/// It is handed `AppState.outboundFrames.publisher`, the privacy-filtered relay, like
/// `ExpertStreamTransport`, and is on the `OutboundFrameConsumer` roster as `gptLiveVideoTrack`.
@MainActor
final class GPTLiveVideoFeed {
    private var pacer: GPTLiveVideoPacer
    private let clock: () -> TimeInterval
    private let sink: (UIImage) -> Void
    private var subscription: AnyCancellable?

    init(pacer: GPTLiveVideoPacer = GPTLiveVideoPacer(),
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         sink: @escaping (UIImage) -> Void) {
        self.pacer = pacer
        self.clock = clock
        self.sink = sink
    }

    func start(framePublisher: PassthroughSubject<UIImage, Never>) {
        subscription = framePublisher.sink { [weak self] image in self?.receive(image) }
    }

    func start(from source: GPTLiveCameraSource) { start(framePublisher: source.frames) }

    func stop() { subscription = nil }

    func setPowerMultiplier(_ multiplier: Double) { pacer.powerMultiplier = multiplier }

    private func receive(_ image: UIImage) {
        guard pacer.accepts(at: clock()) else { return }
        sink(Self.scaled(image))
    }

    /// `image` at the size to send, one point to a pixel. Returned as it is when it already fits.
    static func scaled(_ image: UIImage) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let target = GPTLiveVideoPacer.targetSize(for: pixels)
        guard target != pixels else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
