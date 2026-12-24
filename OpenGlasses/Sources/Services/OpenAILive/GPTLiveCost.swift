import Foundation

/// GPT-Live's price, from OpenAI's model page. The backend model's tokens and tools are billed on
/// top and are not counted here.
enum GPTLiveCost {
    /// The day the rates were read (US dollars a minute).
    static let ratesAsOf = "2026-12-24"
    static let activePerMinute = 0.05
    static let videoExtraPerMinute = 0.02
    static let standbyPerMinute = 0.02

    /// Dollars for a session's time so far.
    static func estimate(_ usage: GPTLiveUsage) -> Double {
        let paused = max(0, usage.pausedSeconds ?? 0)
        let active = max(0, usage.activeSeconds ?? (usage.seconds - paused))
        let video = max(0, usage.videoSeconds ?? 0)
        let perSecond: Double = active * activePerMinute + paused * standbyPerMinute + video * videoExtraPerMinute
        return perSecond / 60
    }

    static var priceLine: String {
        String(localized: "OpenAI bills GPT-Live by the minute: about 5 US cents a minute, 7 with the camera on. That is about $3 an hour, or $4.20 with the camera.")
    }

    static var extrasLine: String {
        String(localized: "Lookups and tools are billed on top.")
    }

    static var connectionCheckLine: String {
        String(localized: "Opens a short session with no microphone and no camera, then closes it. OpenAI bills about one US cent.")
    }
}
