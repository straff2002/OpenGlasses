import XCTest
@testable import OpenGlasses

/// Which way a walking route goes, from where the wearer is and the way they are walking.
final class DirectionSoundTests: XCTestCase {

    private let start = RoutePoint(lat: 51.5, lon: -0.1)
    private let noon = Date(timeIntervalSince1970: 1_800_000_000)

    /// A point `north` and `east` metres from the start.
    private func at(_ north: Double, _ east: Double) -> RoutePoint {
        let perLat = Double.pi / 180 * RouteGeometry.earthRadius
        return RoutePoint(lat: start.lat + north / perLat,
                          lon: start.lon + east / (perLat * cos(start.lat * .pi / 180)))
    }

    private func fix(_ point: RoutePoint, course: Double, accuracy: Double = 5, courseAccuracy: Double = 10,
                     speed: Double = 1.3, age: TimeInterval = 1) -> DirectionSoundGuide.Fix {
        .init(point: point, accuracy: accuracy, course: course, courseAccuracy: courseAccuracy,
              speed: speed, time: noon.addingTimeInterval(-age))
    }

    private func sound(_ fix: DirectionSoundGuide.Fix, leg: [RoutePoint]? = nil, turn: RoutePoint? = nil) -> DirectionSound? {
        DirectionSoundGuide.sound(fix: fix, leg: leg ?? [at(0, 0), at(100, 0)], turn: turn ?? at(100, 0), now: noon)
    }

    // MARK: - Direction

    /// The route runs north. Walking each way gives the side the route is on.
    func testEachDirectionAlongANorthboundStreet() {
        XCTAssertEqual(sound(fix(at(10, 0), course: 0)), .ahead)
        XCTAssertEqual(sound(fix(at(10, 0), course: 350)), .ahead)
        XCTAssertEqual(sound(fix(at(10, 0), course: 90)), .left)
        XCTAssertEqual(sound(fix(at(10, 0), course: 270)), .right)
        XCTAssertEqual(sound(fix(at(10, 0), course: 180)), .behind)
    }

    /// North for 60 m, then east. The turn itself is north-east of the wearer, through the block.
    func testItFollowsABendInsteadOfCuttingAcross() {
        let leg = [at(0, 0), at(60, 0), at(60, 200)]
        let here = at(5, 0)
        XCTAssertEqual(RouteGeometry.bearing(from: here, to: at(60, 200)), 74.6, accuracy: 0.5)
        XCTAssertEqual(sound(fix(here, course: 0), leg: leg, turn: at(60, 200)), .ahead)
    }

    func testDriftingOffThePathPointsBackToIt() {
        XCTAssertEqual(sound(fix(at(10, 18), course: 0)), .left)
        XCTAssertEqual(sound(fix(at(10, -18), course: 0)), .right)
    }

    // MARK: - Saying nothing rather than guessing

    func testSilentWhenItCannotTell() {
        let here = at(10, 0)
        XCTAssertNil(sound(fix(here, course: 0, speed: 0.2)), "standing still has no direction")
        XCTAssertNil(sound(fix(here, course: 0, speed: -1)))
        XCTAssertNil(sound(fix(here, course: -1)))
        XCTAssertNil(sound(fix(here, course: 0, courseAccuracy: -1)))
        XCTAssertNil(sound(fix(here, course: 0, courseAccuracy: 60)))
        XCTAssertNil(sound(fix(here, course: 0, accuracy: 40)))
        XCTAssertNil(sound(fix(here, course: 0, accuracy: -1)))
        XCTAssertNil(sound(fix(here, course: 0, age: 7)), "no fix for a while means they have stopped")
    }

    func testSilentAtTheTurn() {
        XCTAssertNil(sound(fix(at(93, 0), course: 0)))
        XCTAssertEqual(sound(fix(at(80, 0), course: 0)), .ahead)
    }

    /// The first step's leg is one point, and a leg can be missing altogether.
    func testAShortOrEmptyLegAimsAtTheTurn() {
        XCTAssertEqual(sound(fix(at(0, 0), course: 0), leg: [at(0, 0)]), .ahead)
        XCTAssertEqual(sound(fix(at(0, 0), course: 0), leg: []), .ahead)
    }

    // MARK: - Geometry

    func testTurnTakesTheShorterWayRound() {
        XCTAssertEqual(RouteGeometry.turn(from: 350, to: 10), 20)
        XCTAssertEqual(RouteGeometry.turn(from: 10, to: 350), -20)
        XCTAssertEqual(RouteGeometry.turn(from: 0, to: 180), 180)
    }

    func testLookingAheadStopsAtTheEnd() throws {
        let path = [at(0, 0), at(30, 0)]
        let near = try XCTUnwrap(RouteGeometry.point(ahead: 20, along: path, from: at(5, 0)))
        XCTAssertEqual(RouteGeometry.metersDistance(near, at(25, 0)), 0, accuracy: 0.1)
        let end = try XCTUnwrap(RouteGeometry.point(ahead: 500, along: path, from: at(5, 0)))
        XCTAssertEqual(end, at(30, 0))
        XCTAssertNil(RouteGeometry.point(ahead: 20, along: [], from: start))
    }

    // MARK: - Pace

    func testPace() {
        var pacer = DirectionSoundPacer()
        XCTAssertTrue(pacer.shouldPlay(.ahead, now: noon))
        XCTAssertFalse(pacer.shouldPlay(.ahead, now: noon.addingTimeInterval(4)))
        XCTAssertTrue(pacer.shouldPlay(.ahead, now: noon.addingTimeInterval(5)))
        XCTAssertFalse(pacer.shouldPlay(.left, now: noon.addingTimeInterval(6)))
        XCTAssertTrue(pacer.shouldPlay(.left, now: noon.addingTimeInterval(6.5)), "a change is not kept waiting")
        XCTAssertTrue(pacer.shouldPlay(.left, now: noon.addingTimeInterval(9.5)))
    }

    // MARK: - The sound

    /// Peak level on each side of the WAV.
    private func peaks(_ sound: DirectionSound) -> (left: Int, right: Int) {
        let samples = DirectionSoundWave.wav(sound).dropFirst(44).withUnsafeBytes { raw in
            (0..<raw.count / 2).map { Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) }
        }
        let left = stride(from: 0, to: samples.count, by: 2).map { abs(samples[$0]) }.max() ?? 0
        let right = stride(from: 1, to: samples.count, by: 2).map { abs(samples[$0]) }.max() ?? 0
        return (left, right)
    }

    func testEachSidePlaysOnItsSide() {
        XCTAssertGreaterThan(peaks(.left).left, 20_000)
        XCTAssertLessThan(peaks(.left).right, 10)
        XCTAssertGreaterThan(peaks(.right).right, 20_000)
        XCTAssertLessThan(peaks(.right).left, 10)
        XCTAssertEqual(peaks(.ahead).left, peaks(.ahead).right, accuracy: 2)
    }

    /// Bluetooth carries one channel while the glasses' microphone is on, so no two directions may
    /// differ only by side.
    func testEveryDirectionHasItsOwnPattern() {
        let all: [DirectionSound] = [.ahead, .left, .right, .behind]
        XCTAssertEqual(Set(all.map(\.notes)).count, all.count)
    }

    func testTheWaveHeaderMatchesItsData() {
        let data = DirectionSoundWave.wav(.behind)
        let size = data.subdata(in: 40..<44).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        XCTAssertEqual(Int(UInt32(littleEndian: size)), data.count - 44)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(data[22], 2, "two channels")
    }
}
