import CoreLocation
import Foundation

/// Plays the direction sound while a walking route is running (Plan PB). `WalkingRouteService`
/// gives it each fix and the leg being walked; it decides on a one-second tick, so a wearer who
/// stops hears nothing rather than the last direction repeated.
@MainActor
final class DirectionSoundService {
    /// The wearer's switch, read each tick so turning it on or off mid-walk works.
    var isOn: () -> Bool = { Config.navigationDirectionSounds }
    /// Whether the app is quiet: nothing being said, and nobody being listened to.
    var canPlay: () -> Bool = { false }
    var play: (DirectionSound) -> Void = { _ in }
    var now: () -> Date = Date.init

    private var latest: (fix: DirectionSoundGuide.Fix, leg: [RoutePoint], turn: RoutePoint)?
    private var pacer = DirectionSoundPacer()
    private var timer: Timer?

    init() {}

    func update(_ location: CLLocation, step: RouteStep) {
        latest = (.init(point: RoutePoint(lat: location.coordinate.latitude, lon: location.coordinate.longitude),
                        accuracy: location.horizontalAccuracy, course: location.course,
                        courseAccuracy: location.courseAccuracy, speed: location.speed,
                        time: location.timestamp),
                  step.inboundLeg, step.maneuverPoint)
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        latest = nil
        pacer = DirectionSoundPacer()
    }

    /// Internal so tests drive it without a timer.
    func tick() {
        let time = now()
        guard let latest, isOn(), canPlay(),
              let sound = DirectionSoundGuide.sound(fix: latest.fix, leg: latest.leg, turn: latest.turn, now: time),
              pacer.shouldPlay(sound, now: time) else { return }
        play(sound)
    }
}
