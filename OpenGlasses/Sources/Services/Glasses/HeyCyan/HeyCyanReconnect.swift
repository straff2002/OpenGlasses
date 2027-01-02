import Foundation

/// When a lost link to HeyCyan glasses is tried again without a press (Plan IG). Pure: the session
/// tells it what happened and does what it says. The rules are the Even G2 link's (`EvenReconnect`),
/// so that the two families behave alike.
///
/// After an unexpected loss there are five tries, further and further apart, and then it waits for a
/// press. A link that becomes ready starts the count again. Coming back to the foreground, or
/// Bluetooth coming back, is worth one try at once.
///
/// A locked phone or another app on screen changes nothing: the app's `bluetooth-central` background mode
/// lets it connect from there, for as long as iOS keeps it running.
///
/// It never tries after the wearer disconnected or forgot the glasses, after a device turned out not to
/// be this family, while Bluetooth is off or not allowed, or for glasses that aren't the chosen ones or
/// have yet to connect for the first time.
struct HeyCyanReconnect: Equatable, Sendable {

    static let delays = LinkReconnectDelays.seconds

    enum Event: Equatable, Sendable {
        /// An attempt the wearer asked for is starting.
        case connectAsked
        /// Disconnected, forgotten or swapped for another pair: nobody wants the link any more.
        case ended
        /// Connected, and the opening requests are out.
        case ready
        /// An attempt failed, or the link went.
        case lost(mayRetry: Bool)
        case timerFired(token: Int)
        case returnedToForeground
        case bluetoothChanged
    }

    /// How things stand when the event arrives.
    struct Conditions: Equatable, Sendable {
        /// These are the chosen glasses, and they have connected to this phone before.
        var isInUse: Bool
        var bluetooth: HeyCyanBluetoothState

        fileprivate var allowTrying: Bool { isInUse && !bluetooth.isBlocked }
    }

    enum Action: Equatable, Sendable {
        case nothing
        /// Stop the timer, if one runs.
        case cancelTimer
        /// Come back with `timerFired` and this token. Replaces a timer that runs.
        case wait(seconds: TimeInterval, token: Int)
        /// Stop the timer, if one runs, and make one attempt.
        case connect
    }

    /// Delayed tries since the link was last ready, or last asked for.
    private(set) var tries = 0
    /// The link was lost, and nobody ended it.
    private var isOwed = false
    private var isWaiting = false
    /// Names the latest timer, so that an older one does nothing.
    private var token = 0

    init() {}

    mutating func handle(_ event: Event, in conditions: Conditions) -> Action {
        switch event {
        case .connectAsked, .ended, .ready:
            tries = 0
            isOwed = false
            return stopWaiting()
        case .lost(let mayRetry):
            guard mayRetry else {
                isOwed = false
                return stopWaiting()
            }
            isOwed = true
            guard !isWaiting, conditions.allowTrying, tries < Self.delays.count else { return .nothing }
            isWaiting = true
            token += 1
            return .wait(seconds: Self.delays[tries], token: token)
        case .timerFired(let fired):
            guard isWaiting, fired == token else { return .nothing }
            isWaiting = false
            guard isOwed, conditions.allowTrying else { return .nothing }
            tries += 1
            return attempt()
        case .returnedToForeground:
            guard isOwed, conditions.allowTrying else { return .nothing }
            return attempt()
        case .bluetoothChanged:
            if conditions.bluetooth.isBlocked { return stopWaiting() }
            guard isOwed, conditions.bluetooth == .on, conditions.allowTrying else { return .nothing }
            return attempt()
        }
    }

    /// While it is under way nothing is owed. Its failure would say so again.
    private mutating func attempt() -> Action {
        isWaiting = false
        isOwed = false
        return .connect
    }

    private mutating func stopWaiting() -> Action {
        guard isWaiting else { return .nothing }
        isWaiting = false
        return .cancelTimer
    }
}
