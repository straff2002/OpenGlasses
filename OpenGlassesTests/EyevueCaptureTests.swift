import XCTest
@testable import OpenGlasses

/// A photo as the glasses send one, for the tests.
enum EyevueFixture {
    /// A JPEG's shape with nothing repeating in it.
    static func jpeg(_ count: Int) -> [UInt8] {
        var value: UInt32 = 7
        let body = (0..<(count - 4)).map { _ -> UInt8 in
            value = value &* 1_103_515_245 &+ 12345
            return UInt8(value >> 16 & 0xFF)
        }
        return [0xFF, 0xD8] + body + [0xFF, 0xD9]
    }

    static func start(_ size: Int) -> EyevueFrame {
        EyevueFrame(command: 0x97, payload: [0, 0, UInt8(size >> 8), UInt8(size & 0xFF), 2])
    }

    static func blocks(_ bytes: [UInt8], repeating repeated: Set<Int> = []) -> [EyevueFrame] {
        stride(from: 0, to: bytes.count, by: 496).enumerated().flatMap { index, offset -> [EyevueFrame] in
            let frame = EyevueFrame(command: 0x98, payload: [0, 0, UInt8(offset >> 8), UInt8(offset & 0xFF)]
                                        + bytes[offset..<min(offset + 496, bytes.count)])
            return repeated.contains(index) ? [frame, frame] : [frame]
        }
    }

    static let end = EyevueFrame(command: 0x99, payload: [0])
}

/// Plan OZ — a photo's repair, and the machine that asks for one.
final class EyevueCaptureTests: XCTestCase {

    // MARK: The photo

    private func finish(_ bytes: [UInt8], announced: Int, repeating: Set<Int> = []) -> Result<Data, EyevuePhotoTransfer.Failure> {
        var transfer = EyevuePhotoTransfer(start: EyevueFixture.start(announced))!
        for block in EyevueFixture.blocks(bytes, repeating: repeating) { transfer.add(block: block) }
        return transfer.finish()
    }

    func testAWholePhotoIsUntouched() {
        let photo = EyevueFixture.jpeg(5000)
        XCTAssertEqual(finish(photo, announced: 5000), .success(Data(photo)))
    }

    func testARepeatedBlockIsRemovedWhereverItIs() {
        let photo = EyevueFixture.jpeg(5000)
        for index in 0..<10 {
            XCTAssertEqual(finish(photo, announced: 5000, repeating: [index]), .success(Data(photo)), "block \(index)")
        }
        XCTAssertEqual(finish(photo, announced: 5000, repeating: [1, 6]), .success(Data(photo)), "two of them")
    }

    func testPaddingIsTrimmedWhetherOrNotItWasCounted() {
        let photo = EyevueFixture.jpeg(5000)
        XCTAssertEqual(finish(photo + [0, 0, 0], announced: 5003), .success(Data(photo)))
        XCTAssertEqual(finish(photo + [0, 0, 0], announced: 5000), .success(Data(photo)))
        XCTAssertEqual(finish(photo + [0, 0, 0], announced: 5000, repeating: [3]), .success(Data(photo)))
    }

    func testADamagedPhotoIsNeverHandedOver() {
        let photo = EyevueFixture.jpeg(5000)
        XCTAssertEqual(finish(Array(photo.dropLast(496)), announced: 5000), .failure(.incomplete))
        // Longer than announced, with nothing repeated to explain it.
        XCTAssertEqual(finish(photo, announced: 4500), .failure(.damaged))
        XCTAssertEqual(finish([UInt8](repeating: 9, count: 900), announced: 900), .failure(.notAJPEG))
    }

    func testAStartWithNoUsableSizeIsNotAStart() {
        XCTAssertNil(EyevuePhotoTransfer(start: EyevueFrame(command: 0x97, payload: [0, 0])))
        XCTAssertNil(EyevuePhotoTransfer(start: EyevueFixture.start(0)))
        XCTAssertNil(EyevuePhotoTransfer(start: EyevueFrame(command: 0x97, payload: [0xFF, 0xFF, 0, 0, 0])))
        XCTAssertNil(EyevuePhotoTransfer(start: EyevueFixture.end))
    }

    // MARK: The machine

    private var machine = EyevueCaptureMachine()

    override func setUp() {
        machine = EyevueCaptureMachine()
        machine.conditions.isConnected = true
    }

    private func send(_ frames: [EyevueFrame], at now: TimeInterval) -> [EyevueCaptureMachine.Effect] {
        frames.flatMap { machine.handle(.photoFrame($0), at: now) }.filter { if case .note = $0 { false } else { true } }
    }

    private func step(_ input: EyevueCaptureMachine.Input, at now: TimeInterval) -> [EyevueCaptureMachine.Effect] {
        machine.handle(input, at: now).filter { if case .note = $0 { false } else { true } }
    }

    private func whole(_ photo: [UInt8]) -> [EyevueFrame] {
        [EyevueFixture.start(photo.count)] + EyevueFixture.blocks(photo) + [EyevueFixture.end]
    }

    func testOnePhoto() {
        let photo = EyevueFixture.jpeg(1200)
        XCTAssertEqual(step(.request(1), at: 0), [.send(.photo)])
        XCTAssertTrue(machine.isBusy)
        XCTAssertEqual(send(whole(photo), at: 2.5), [.finished(1, .success(Data(photo)))])
        XCTAssertFalse(machine.isBusy)
        XCTAssertEqual(machine.lastBlocks, 3)
    }

    func testASecondRequestWaitsForTheFirst() {
        let photo = EyevueFixture.jpeg(1200)
        _ = step(.request(1), at: 0)
        XCTAssertEqual(step(.request(2), at: 0.1), [])
        XCTAssertEqual(send(whole(photo), at: 2.5), [.finished(1, .success(Data(photo))), .send(.photo)])
        XCTAssertEqual(send(whole(photo), at: 5), [.finished(2, .success(Data(photo)))])
    }

    func testAPhotoThatNeverComesIsAskedForOnceMore() {
        XCTAssertEqual(step(.request(1), at: 0), [.send(.photo)])
        XCTAssertEqual(step(.tick, at: 5.9), [])
        XCTAssertEqual(step(.tick, at: 6), [.send(.photo)])
        XCTAssertEqual(step(.tick, at: 12), [.finished(1, .failure(.noPhoto))])
        XCTAssertEqual(step(.tick, at: 30), [])
    }

    func testAPhotoThatStopsShortIsAskedForOnceMore() {
        let photo = EyevueFixture.jpeg(1200)
        let short = Array(whole(photo).prefix(2))
        _ = step(.request(1), at: 0)
        XCTAssertEqual(send(short, at: 2), [])
        XCTAssertEqual(step(.tick, at: 5), [.send(.photo)])
        XCTAssertEqual(send(short, at: 7), [])
        XCTAssertEqual(step(.tick, at: 10), [.finished(1, .failure(.incomplete))])
    }

    /// Everything came but the frame that says so.
    func testALostEndFrameDoesNotLoseThePhoto() {
        let photo = EyevueFixture.jpeg(1200)
        _ = step(.request(1), at: 0)
        XCTAssertEqual(send(Array(whole(photo).dropLast()), at: 2), [])
        XCTAssertEqual(step(.tick, at: 5), [.finished(1, .success(Data(photo)))])
    }

    func testRefusalsSendNothing() {
        machine.conditions.microphoneOpen = true
        XCTAssertEqual(step(.request(1), at: 0), [.finished(1, .failure(.microphoneOpen))])
        machine.conditions = .init()
        XCTAssertEqual(step(.request(2), at: 0), [.finished(2, .failure(.notConnected))])
    }

    func testAPhotoWaitsForTheMicrophoneToSettle() {
        machine.conditions.photoBlockedUntil = 0.5
        XCTAssertEqual(step(.request(1), at: 0), [])
        XCTAssertEqual(step(.tick, at: 0.4), [])
        XCTAssertEqual(step(.tick, at: 0.5), [.send(.photo)])
    }

    /// The photo of a request that was dropped must not answer the next one.
    func testADroppedRequestsPhotoIsNotTheNextOnes() {
        let first = EyevueFixture.jpeg(1200), second = EyevueFixture.jpeg(1300)
        _ = step(.request(1), at: 0)
        XCTAssertEqual(step(.cancel(1), at: 1), [.finished(1, .failure(.cancelled))])
        XCTAssertEqual(step(.request(2), at: 1.5), [], "the first photo is still on its way")
        XCTAssertEqual(send(whole(first), at: 2.5), [.send(.photo)])
        XCTAssertEqual(send(whole(second), at: 5), [.finished(2, .success(Data(second)))])
    }

    func testADroppedRequestWhosePhotoNeverComesHoldsNothingUpForLong() {
        _ = step(.request(1), at: 0)
        _ = step(.cancel(1), at: 1)
        _ = step(.request(2), at: 1.5)
        XCTAssertEqual(step(.tick, at: 5), [.send(.photo)])
    }

    func testALostLinkFailsEverythingWaiting() {
        _ = step(.request(1), at: 0)
        _ = step(.request(2), at: 0)
        XCTAssertEqual(step(.disconnected, at: 1),
                       [.finished(1, .failure(.notConnected)), .finished(2, .failure(.notConnected))])
        XCTAssertFalse(machine.isBusy)
    }

    func testAPhotoNobodyAskedForIsIgnored() {
        XCTAssertEqual(send(whole(EyevueFixture.jpeg(1200)), at: 1), [])
        XCTAssertFalse(machine.isBusy)
    }
}
