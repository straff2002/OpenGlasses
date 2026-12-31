import Foundation

/// How something the app found by itself (a price drop, a headline, an awaited letter) reaches the
/// wearer (Plans JO and LM P5). It is always filed as well; this is what happens on top of that.
///
/// A finding made in a background wake used to be filed and nothing else, so it reached nobody until
/// the app was next opened.
enum FindingDelivery: Equatable, Sendable {
    case say
    case notify(sound: Bool)
    /// Filed only.
    case none

    /// - Parameters:
    ///   - canBeHeard: someone is there, and nothing else is being said or heard.
    ///   - inFront: the app is on the screen.
    ///   - quiet: the wearer's quiet hours. A notification then makes no sound.
    static func decide(canBeHeard: Bool, inFront: Bool, quiet: Bool) -> FindingDelivery {
        if canBeHeard && !quiet { return .say }
        return inFront ? .none : .notify(sound: !quiet)
    }
}
