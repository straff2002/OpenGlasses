import CoreGraphics
import Foundation

/// How many camera frames go to GPT-Live and how large. The model samples what it is sent, so more
/// only costs uplink, battery and blur passes.
struct GPTLiveVideoPacer {
    static let longestSide: CGFloat = 1280

    let maxFramesPerSecond: Double
    /// Stretches the interval to save power. Never below 1.
    var powerMultiplier: Double {
        didSet { powerMultiplier = max(1, powerMultiplier) }
    }
    private var lastFrame: TimeInterval?

    init(maxFramesPerSecond: Double = 5, powerMultiplier: Double = 1) {
        self.maxFramesPerSecond = max(0.1, maxFramesPerSecond)
        self.powerMultiplier = max(1, powerMultiplier)
    }

    var interval: TimeInterval { powerMultiplier / maxFramesPerSecond }

    /// Whether a frame arriving at `now` is sent. `now` is any clock that counts seconds.
    mutating func accepts(at now: TimeInterval) -> Bool {
        // A millisecond of slack: a camera at exactly the cap would otherwise lose every other
        // frame to rounding. A clock that went backwards starts again.
        if let lastFrame, now >= lastFrame, now - lastFrame < interval - 0.001 { return false }
        lastFrame = now
        return true
    }

    /// The size to send, in pixels: longest side at most 1280, never enlarged.
    static func targetSize(for size: CGSize) -> CGSize {
        let longest = max(size.width, size.height)
        guard longest > longestSide else { return size }
        let scale = longestSide / longest
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }
}
