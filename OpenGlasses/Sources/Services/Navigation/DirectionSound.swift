import Foundation

/// A short sound that shows which way a walking route goes (Plan PB).
///
/// The direction is told twice: by the side it plays on, and by its pattern. The pattern is what
/// matters when the glasses' microphone is in use, because Bluetooth then carries one channel and
/// both sides sound the same.
enum DirectionSound: Equatable, Sendable {
    /// Carry on: one note.
    case ahead
    /// The route is to the left: two falling notes.
    case left
    /// The route is to the right: two rising notes.
    case right
    /// The route is behind: three low notes.
    case behind

    /// Within this many degrees of the way they are walking counts as straight on. GPS course
    /// wanders by 10–20° at walking speed.
    static let aheadWithin = 30.0
    static let behindBeyond = 135.0

    /// `relative` is degrees clockwise from the way the wearer is walking, -180...180.
    init(relative: Double) {
        switch abs(relative) {
        case ...Self.aheadWithin: self = .ahead
        case Self.behindBeyond...: self = .behind
        default: self = relative < 0 ? .left : .right
        }
    }

    var notes: [Double] {
        switch self {
        case .ahead: return [660]
        case .left: return [660, 440]
        case .right: return [660, 990]
        case .behind: return [330, 330, 330]
        }
    }

    /// -1 is fully left, 1 fully right.
    var pan: Double {
        switch self {
        case .ahead, .behind: return 0
        case .left: return -1
        case .right: return 1
        }
    }
}

/// Works out which way the route goes from where the wearer is and the way they are walking.
///
/// Pure. It answers nil rather than guess: standing still has no direction of travel, and a poor
/// fix can put the wearer on the other side of the street. The app has no reading of which way the
/// head is turned, so this follows the walk, not the face.
enum DirectionSoundGuide {

    struct Fix: Equatable, Sendable {
        var point: RoutePoint
        /// Metres; negative when iOS has no reading.
        var accuracy: Double
        /// Degrees clockwise from north; negative when iOS has no reading.
        var course: Double
        /// Degrees; negative when iOS has no reading.
        var courseAccuracy: Double
        /// Metres a second; negative when iOS has no reading.
        var speed: Double
        var time: Date
    }

    static let slowestWalk = 0.6
    static let worstAccuracy = 25.0
    static let worstCourseAccuracy = 40.0
    /// Fixes come every 3 m while guiding, so an older one means the wearer has stopped.
    static let oldestFix: TimeInterval = 6
    /// How far along the path to aim. Short enough to follow a bend, long enough that a few
    /// metres of GPS error do not swing it.
    static let lookAhead = 20.0
    /// Closer than this to the turn, the bearing means nothing and the spoken cue has said it.
    static let quietNearTurn = 10.0

    static func sound(fix: Fix, leg: [RoutePoint], turn: RoutePoint, now: Date) -> DirectionSound? {
        let age = now.timeIntervalSince(fix.time)
        guard age <= oldestFix,
              fix.accuracy > 0, fix.accuracy <= worstAccuracy,
              fix.speed >= slowestWalk,
              fix.course >= 0, fix.courseAccuracy >= 0, fix.courseAccuracy <= worstCourseAccuracy,
              RouteGeometry.metersDistance(fix.point, turn) > quietNearTurn else { return nil }
        let target = RouteGeometry.point(ahead: max(lookAhead, fix.accuracy * 1.5), along: leg + [turn], from: fix.point)
        guard let target, RouteGeometry.metersDistance(fix.point, target) > quietNearTurn / 2 else { return nil }
        let bearing = RouteGeometry.bearing(from: fix.point, to: target)
        return DirectionSound(relative: RouteGeometry.turn(from: fix.course, to: bearing))
    }
}

extension RouteGeometry {

    /// Degrees clockwise from north, 0..<360.
    static func bearing(from a: RoutePoint, to b: RoutePoint) -> Double {
        let lat1 = a.lat * .pi / 180, lat2 = b.lat * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The shorter way round from one heading to another, -180...180, clockwise positive.
    static func turn(from: Double, to: Double) -> Double {
        let difference = (to - from).truncatingRemainder(dividingBy: 360)
        if difference > 180 { return difference - 360 }
        if difference < -180 { return difference + 360 }
        return difference
    }

    /// The point `metres` further along `path` than its nearest point to `point`, or its end when
    /// that comes first. Following the path keeps the cue on the pavement; aiming straight at the
    /// next turn would lead across the road or through a building on a bend.
    static func point(ahead metres: Double, along path: [RoutePoint], from point: RoutePoint) -> RoutePoint? {
        guard let first = path.first else { return nil }
        let metresPerLat = .pi / 180 * earthRadius
        let metresPerLon = metresPerLat * cos(point.lat * .pi / 180)
        let xy = path.map { (x: ($0.lon - point.lon) * metresPerLon, y: ($0.lat - point.lat) * metresPerLat) }

        var nearest = (index: 0, t: 0.0, distance: Double.infinity)
        for i in 0..<max(0, xy.count - 1) {
            let a = xy[i], b = xy[i + 1]
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            guard lengthSquared > 0 else { continue }
            let t = max(0, min(1, (-a.x * dx - a.y * dy) / lengthSquared))
            let distance = hypot(a.x + t * dx, a.y + t * dy)
            if distance < nearest.distance { nearest = (i, t, distance) }
        }
        guard nearest.distance.isFinite else { return first }

        var left = metres
        var t = nearest.t
        for i in nearest.index..<(xy.count - 1) {
            let a = xy[i], b = xy[i + 1]
            let length = hypot(b.x - a.x, b.y - a.y)
            let available = length * (1 - t)
            if length > 0, left <= available {
                let s = t + left / length
                return RoutePoint(lat: point.lat + (a.y + s * (b.y - a.y)) / metresPerLat,
                                  lon: point.lon + (a.x + s * (b.x - a.x)) / metresPerLon)
            }
            left -= available
            t = 0
        }
        return path.last
    }
}

/// How often the sound plays: seldom on the right way, more often off it, and at once when the
/// direction changes.
struct DirectionSoundPacer: Equatable, Sendable {
    static let whenAhead: TimeInterval = 5
    static let whenOff: TimeInterval = 3
    static let shortestGap: TimeInterval = 1.5

    private var last: DirectionSound?
    private var lastAt: Date?

    init() {}

    mutating func shouldPlay(_ sound: DirectionSound, now: Date) -> Bool {
        if let lastAt {
            let gap = sound != last ? Self.shortestGap : (sound == .ahead ? Self.whenAhead : Self.whenOff)
            guard now.timeIntervalSince(lastAt) >= gap else { return false }
        }
        last = sound
        lastAt = now
        return true
    }
}

/// The sound itself, as a stereo WAV. The pan is by loudness alone, so nothing cancels when a
/// one-channel route adds the two sides together.
enum DirectionSoundWave {
    static let sampleRate = 44_100
    static let noteLength = 0.09
    static let noteGap = 0.04

    static func wav(_ sound: DirectionSound) -> Data {
        let angle = (sound.pan + 1) * .pi / 4
        let gains = [cos(angle), sin(angle)]
        var samples: [Int16] = []
        for (index, frequency) in sound.notes.enumerated() {
            if index > 0 { samples += [Int16](repeating: 0, count: Int(noteGap * Double(sampleRate)) * 2) }
            let count = Int(noteLength * Double(sampleRate))
            for i in 0..<count {
                let t = Double(i) / Double(sampleRate)
                let envelope = min(1, t / 0.008, (noteLength - t) / 0.04)
                let value = sin(2 * .pi * frequency * t) * envelope * 0.8
                for gain in gains { samples.append(Int16(value * gain * Double(Int16.max))) }
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = samples.count * 2
        data.append(contentsOf: "RIFF".utf8); append(UInt32(36 + bytes)); data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16)); append(UInt16(1)); append(UInt16(2)); append(UInt32(sampleRate))
        append(UInt32(sampleRate * 4)); append(UInt16(4)); append(UInt16(16))
        data.append(contentsOf: "data".utf8); append(UInt32(bytes))
        for sample in samples { append(sample) }
        return data
    }
}
