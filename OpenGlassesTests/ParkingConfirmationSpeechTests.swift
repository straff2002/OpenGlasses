import Combine
import CoreLocation
import XCTest
@testable import OpenGlasses

/// The line after an automatic save follows Speaker Mode; its notification is always left.
@MainActor
final class ParkingConfirmationSpeechTests: XCTestCase {

    private final class Phone {
        @Published var carPlay = false
        @Published var location: CLLocation?
    }

    private var directory: URL!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var said: [String] = []
    private var notified = 0

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParkingConfirmationSpeechTests_\(UUID().uuidString)", isDirectory: true)
        clock = Date(timeIntervalSince1970: 1_800_000_000)
        said = []
        notified = 0
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    /// Drives for five minutes with CarPlay on, then gets out.
    private func drive(_ service: ParkingCaptureService) async {
        service.speak = { [weak self] in self?.said.append($0) }
        service.notify = { [weak self] _, _ in self?.notified += 1 }
        service.now = { [weak self] in self?.clock ?? Date() }
        service.settings = { .init(carPlayCapture: true, motionCapture: false) }
        let phone = Phone()
        service.attach(carPlay: phone.$carPlay, locations: phone.$location)
        phone.carPlay = true
        phone.location = CLLocation(coordinate: .init(latitude: 1, longitude: 2), altitude: 0, horizontalAccuracy: 10,
                                    verticalAccuracy: -1, timestamp: clock.addingTimeInterval(290))
        clock += 300
        phone.carPlay = false
        await service.confirmation?.value
    }

    private func makeService() -> ParkingCaptureService {
        ParkingCaptureService(store: ParkingStore(directory: directory, keepHistory: { false }))
    }

    func testTheConfirmationIsSpokenOnlyWhereItMayBe() async {
        for maySpeak in [true, false] {
            said = []
            notified = 0
            let service = makeService()
            service.settle = {}
            service.maySpeak = { maySpeak }
            await drive(service)
            XCTAssertNotNil(service.confirmation, "a spot was saved")
            XCTAssertEqual(said, maySpeak ? [ParkingAutoSaveAnnouncement.spokenConfirmation] : [])
            XCTAssertEqual(notified, 1)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// The sound reaches the phone's speaker only after CarPlay has gone.
    func testTheSpeakerIsAskedAboutAfterTheWait() async {
        var onTheCar = true
        let service = makeService()
        service.maySpeak = { onTheCar }
        service.settle = { onTheCar = false }
        await drive(service)
        XCTAssertTrue(said.isEmpty)
        XCTAssertEqual(notified, 1)
    }
}
