import XCTest
@testable import OpenGlasses

#if !AVENKIN_PHONE_ONLY
@MainActor
private final class RecordingEyevueTransport: EyevueTransport {
    var onEvent: ((EyevueTransportEvent) -> Void)?
    var onNotify: ((EyevueChannel, [UInt8]) -> Void)?
    private(set) var written: [[UInt8]] = []
    private(set) var connects: [UUID] = []
    private(set) var disconnects = 0

    func connect(peripheralID: UUID) { connects.append(peripheralID) }
    func disconnect() { disconnects += 1 }
    func write(frame: [UInt8]) { written.append(frame) }

    /// The command byte of each frame written, in order.
    var commands: [UInt8] { written.map { $0[4] } }

    func send(_ frame: EyevueFrame, on channel: EyevueChannel = .command) {
        onNotify?(channel, frame.wrapped(header: channel.header, footer: channel.footer))
    }
}

/// Plan OZ — the EYEVUE session over a recording fake transport.
@MainActor
final class EyevueSessionTests: XCTestCase {

    private var now: TimeInterval = 0
    private var transport: RecordingEyevueTransport!
    private var session: EyevueGlassesSession!
    private var timers: [(seconds: TimeInterval, action: @MainActor () -> Void)] = []
    private var saved: [(String, Any?)] = []
    private let glasses = UUID()

    override func setUp() async throws {
        saved = ["cameraBackend", "eyevuePeripheralID", "eyevueGlassesName"]
            .map { ($0, UserDefaults.standard.object(forKey: $0)) }
        Config.eyevuePeripheralID = nil
        Config.eyevueGlassesName = nil
        now = 0
        timers = []
        transport = RecordingEyevueTransport()
        session = EyevueGlassesSession(
            transport: transport, clock: { [unowned self] in self.now }, autoTick: false, isInUse: { _ in true },
            schedule: { [unowned self] seconds, action in
                self.timers.append((seconds, action))
                return {}
            })
    }

    override func tearDown() async throws {
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
    }

    private func advance(by seconds: TimeInterval) {
        for _ in 0..<Int((seconds / 0.1).rounded()) {
            now += 0.1
            session.tick()
        }
    }

    private func open() {
        session.connect(to: glasses)
        transport.onEvent?(.connected)
        transport.onEvent?(.services(["AE00", "AA12", "180F"]))
        transport.onEvent?(.channelReady(photos: true))
        advance(by: 1.5)
    }

    func testOpeningAsksOneThingAtATimeAndOnlyOnceTheChannelIsReady() {
        session.connect(to: glasses)
        XCTAssertEqual(transport.connects, [glasses])
        transport.onEvent?(.connected)
        advance(by: 1)
        XCTAssertEqual(transport.written.count, 0)
        transport.onEvent?(.channelReady(photos: true))
        XCTAssertEqual(transport.commands, [0x59])
        XCTAssertFalse(session.isConnected)
        advance(by: 1.5)
        XCTAssertEqual(transport.commands, [0x59, 0x55, 0x64, 0x95, 0x17])
        XCTAssertTrue(session.isConnected)
        XCTAssertEqual(session.phase, .ready)
    }

    func testReadings() {
        open()
        transport.send(EyevueFrame(command: 0x17, payload: [0x38, 0x36, 0]))
        transport.send(EyevueFrame(command: 0x55, payload: [1, 5, 4, 1, 3, 4, 2]))
        XCTAssertEqual(session.battery, EyevueBattery(level: 86, isCharging: false))
        XCTAssertEqual(session.versions?.bluetooth, "1.5.4")
        let record = session.reportRecord(cameraIsTheseGlasses: true)
        XCTAssertEqual(record.openingSent, 5)
        XCTAssertEqual(record.openingAnswered, 2)
    }

    func testAPhotoFromRequestToPicture() async throws {
        open()
        let photo = EyevueFixture.jpeg(1200)
        let capture = Task { try await session.capturePhoto() }
        while !session.captureInProgress { await Task.yield() }
        XCTAssertEqual(transport.written.last, [0xAB, 0x55, 0x00, 0x03, 0x22, 0x31, 0x53])
        // The same command byte on the other channel is a voice event, not a photo.
        transport.send(EyevueFixture.start(9), on: .command)
        now += 2.2
        for frame in [EyevueFixture.start(1200)] + EyevueFixture.blocks(photo, repeating: [1]) + [EyevueFixture.end] {
            transport.send(frame, on: .photo)
        }
        let data = try await capture.value
        XCTAssertEqual(data, Data(photo))
        XCTAssertFalse(session.captureInProgress)
        XCTAssertEqual(session.reportRecord(cameraIsTheseGlasses: true).captures.first?.outcome, .photo(bytes: 1200))
    }

    /// The answer comes on the command channel, and the photo that should follow on the other.
    func testTheAnswerToAPhotoRequestReachesTheCapture() async {
        open()
        for (answered, wait) in [(false, 6.2), (true, 12.2)] {
            let capture = Task { try await session.capturePhoto() }
            while !session.captureInProgress { await Task.yield() }
            let asked = transport.commands.filter { $0 == 0x22 }.count
            for _ in 0..<Int(wait * 10) where session.captureInProgress {
                if answered { transport.send(EyevueFrame(command: 0x22, payload: [1])) }
                advance(by: 0.1)
            }
            XCTAssertFalse(session.captureInProgress, "answered: \(answered)")
            XCTAssertEqual(transport.commands.filter { $0 == 0x22 }.count, asked + 1)
            do {
                _ = try await capture.value
                XCTFail("no photo came")
            } catch {
                XCTAssertEqual(error as? EyevueCaptureError, .noPhoto)
            }
        }
        let seconds = session.reportRecord(cameraIsTheseGlasses: true).captures.map(\.seconds)
        XCTAssertEqual(seconds.count, 2)
        XCTAssertEqual(seconds.first ?? 0, 6, accuracy: 0.2)
        XCTAssertEqual(seconds.last ?? 0, 12, accuracy: 0.2)
    }

    func testAPhotoFailsWhenTheLinkGoes() async {
        open()
        let capture = Task { try await session.capturePhoto() }
        while !session.captureInProgress { await Task.yield() }
        transport.onEvent?(.disconnected(reason: "link lost: 6"))
        do {
            _ = try await capture.value
            XCTFail("the link is gone")
        } catch {
            XCTAssertEqual(error as? EyevueCaptureError, .notConnected)
        }
        XCTAssertEqual(session.phase, .disconnected)
    }

    func testNoPhotoChannelIsSaidAtOnce() async {
        session.connect(to: glasses)
        transport.onEvent?(.connected)
        transport.onEvent?(.channelReady(photos: false))
        advance(by: 1.5)
        do {
            _ = try await session.capturePhoto()
            XCTFail("no channel to send one on")
        } catch {
            XCTAssertEqual(error as? EyevueCaptureError, .noPhoto)
        }
    }

    func testTheMicrophoneIsCountedAndStopped() async {
        open()
        session.startMicrophone()
        XCTAssertEqual(transport.commands.last, 0x57)
        for _ in 0..<5 { transport.send(EyevueFrame(command: 0x46, payload: [UInt8](repeating: 0x4B, count: 40))) }
        XCTAssertEqual(session.microphonePackets, 5)
        do {
            _ = try await session.capturePhoto()
            XCTFail("the microphone has the glasses")
        } catch {
            XCTAssertEqual(error as? EyevueCaptureError, .microphoneOpen)
        }
        advance(by: 0.1)
        session.stopMicrophone()
        XCTAssertEqual(transport.commands.last, 0x56)
        transport.send(EyevueFrame(command: 0x46, payload: [1]))
        XCTAssertEqual(session.microphonePackets, 5, "nothing is counted once it is off")
    }

    func testAMicrophoneThatNeverStartsIsTurnedOffAgain() {
        open()
        session.startMicrophone()
        advance(by: 3.2)
        XCTAssertFalse(session.microphoneOpen)
        XCTAssertEqual(transport.commands.last, 0x56)
        XCTAssertNotNil(session.microphoneProblem)
    }

    // MARK: The wrong glasses

    func testAnotherMakersGlassesAreNamed() {
        Config.eyevuePeripheralID = glasses.uuidString
        session.connect(to: glasses)
        transport.onEvent?(.connected)
        transport.onEvent?(.services([HeyCyanDiscovery.serialService]))
        transport.onEvent?(.serviceMissing)
        XCTAssertEqual(session.phase, .notThisFamily)
        XCTAssertEqual(session.otherFamily, .heyCyan)
        XCTAssertTrue(timers.isEmpty, "trying again would find the same glasses")
        let detail = GlassesFamilyStatus.eyevueRow(session.linkReading).detail
        XCTAssertTrue(detail?.contains("choose HeyCyan glasses") == true, detail ?? "nil")
        transport.onEvent?(.disconnected(reason: nil))
        XCTAssertEqual(session.phase, .notThisFamily, "it stays the answer")
    }

    /// The report that started this: EYEVUE glasses, paired as HeyCyan.
    func testEyevueGlassesPairedAsHeyCyanAreNamed() {
        let saved = Config.heyCyanPeripheralID
        defer { Config.heyCyanPeripheralID = saved }
        Config.heyCyanPeripheralID = glasses.uuidString
        let wrong = RecordingHeyCyanTransport()
        let heyCyan = HeyCyanGlassesSession(transport: wrong, clock: { 0 }, autoTick: false)
        heyCyan.connect(to: glasses)
        wrong.onEvent?(.connected)
        wrong.onEvent?(.services(["AE00", "AA12", "180F"]))
        wrong.onEvent?(.serialServiceMissing)
        XCTAssertEqual(heyCyan.otherFamily, .eyevue)
        let detail = GlassesFamilyStatus.heyCyanRow(heyCyan.linkReading).detail
        XCTAssertTrue(detail?.contains("choose EYEVUE glasses") == true, detail ?? "nil")
        XCTAssertTrue(GlassesFamilyStatus.heyCyanPill(heyCyan.linkReading, glassesSupported: true)?
            .hint?.contains("EYEVUE") == true)
    }

    // MARK: Losing the link

    func testALostLinkIsTriedAgainAndTheWearersDisconnectIsNot() {
        open()
        transport.onEvent?(.disconnected(reason: "link lost: 6"))
        XCTAssertEqual(timers.map(\.seconds), [LinkReconnectDelays.seconds[0]])
        timers[0].action()
        XCTAssertEqual(transport.connects.count, 2)
        session.disconnect()
        XCTAssertEqual(timers.count, 1)
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertEqual(session.reportRecord(cameraIsTheseGlasses: true).lastConnect, .disconnectedByWearer)
    }

    func testComingBackToTheAppTriesAtOnce() {
        open()
        transport.onEvent?(.disconnected(reason: "link lost: 6"))
        transport.onEvent?(.returnedToForeground)
        XCTAssertEqual(transport.connects.count, 2)
        timers[0].action()
        XCTAssertEqual(transport.connects.count, 2, "the try it was waiting for has been made")
    }

    func testAConnectThatNeverFinishesIsGivenUp() {
        session.remember(glasses, name: "E09-12AB")
        session.connect(to: glasses)
        advance(by: 29.5)
        XCTAssertEqual(session.phase, .connecting)
        advance(by: 1)
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertTrue(timers.isEmpty, "glasses just picked are the pairing screen's business")
    }

    // MARK: Voice

    /// The glasses' sound comes through iOS, under the name they were paired by here.
    func testTheirNameIsHowGlassesMicFindsThem() {
        GlassesFamily.choose(.eyevue)
        session.remember(glasses, name: "E09-12AB")
        XCTAssertEqual(Config.chosenGlassesPortName, "E09-12AB")
        XCTAssertTrue(MicRoutePolicy.isGlasses(portName: "E09-12AB", chosenName: Config.chosenGlassesPortName))
        XCTAssertFalse(MicRoutePolicy.isGlasses(portName: "E09-1111", chosenName: Config.chosenGlassesPortName))
        GlassesFamily.choose(.heyCyan)
        XCTAssertNil(Config.chosenGlassesPortName, "only while they are the chosen glasses")
        session.forget()
        XCTAssertNil(Config.eyevueGlassesName)
        XCTAssertNil(Config.eyevuePeripheralID)
    }

    // MARK: The camera

    func testTheCameraIsStillsOnlyAndJudgesItsOwnLink() async {
        let camera = EyevueCameraBackend(session: session)
        XCTAssertTrue(camera.judgesItsOwnLink)
        XCTAssertFalse(camera.isReady(configuringIfNeeded: true))
        XCTAssertTrue(transport.connects.isEmpty, "asking doesn't connect")
        open()
        XCTAssertTrue(camera.isReady(configuringIfNeeded: false))
        XCTAssertEqual(camera.capabilities, GlassesFamily.eyevue.descriptor.capabilities)
        do {
            try await camera.startStreaming()
            XCTFail("no live video")
        } catch {
            XCTAssertEqual(error as? HeyCyanCameraBackendError, .noLiveVideo)
        }
    }

    // MARK: The report

    func testTheReportSaysWhatHappenedAndNamesNobody() {
        session.remember(glasses, name: "E09-12AB")
        open()
        transport.send(EyevueFrame(command: 0x64, payload: [0x54, 0x31, 0, 0, 0x30, 0x33, 0x31, 0x33]))
        let lines = EyevueReport.lines(for: session.reportRecord(cameraIsTheseGlasses: true))
        XCTAssertTrue(lines.contains("Link: ready, last connect ready"))
        XCTAssertTrue(lines.contains("Project: T1 0313"))
        XCTAssertTrue(lines.contains("Opening requests: 1 of 5 answered"))
        for line in lines {
            XCTAssertFalse(line.contains("12AB"), line)
            XCTAssertFalse(HeyCyanReport.holdsIdentifier(line), line)
        }
        XCTAssertEqual(EyevueReport.lines(for: nil), [])
    }
}

#endif

/// Plan OZ — the pairing flow and the tick list.
final class EyevuePairingFlowTests: XCTestCase {

    func testFromTheNotesToATestPhoto() {
        let id = UUID()
        var flow = EyevuePairingFlow()
        XCTAssertEqual(flow.handle(.begin), [.startScan])
        XCTAssertEqual(flow.handle(.linkPhase(.ready)), [])
        XCTAssertEqual(flow.stage, .choosing, "the list waits for the wearer")
        XCTAssertEqual(flow.handle(.pick(id, name: "E09-12AB")),
                       [.stopScan, .remember(id, name: "E09-12AB"), .connect(id)])
        XCTAssertFalse(flow.canTakeTestPhoto)
        _ = flow.handle(.linkPhase(.ready))
        XCTAssertEqual(flow.handle(.takeTestPhoto), [.takePhoto])
        XCTAssertEqual(flow.handle(.takeTestPhoto), [], "one at a time")
        _ = flow.handle(.photoTaken(bytes: 12216, seconds: 2.9))
        XCTAssertEqual(flow.photo, .took(bytes: 12216, seconds: 2.9))
        XCTAssertEqual(flow.handle(.forget), [.disconnect, .forget, .startScan])
    }

    func testARememberedPairConnectsWithoutAScan() {
        let id = UUID()
        var flow = EyevuePairingFlow(remembered: id)
        XCTAssertEqual(flow.handle(.begin), [.connect(id)])
        _ = flow.handle(.linkPhase(.disconnected))
        XCTAssertTrue(flow.canReconnect)
        XCTAssertEqual(flow.handle(.reconnect), [.connect(id)])
    }

    func testTicks() {
        XCTAssertEqual(EyevueTryList.ticked(from: ["photo", "gone"]), ["photo"])
        XCTAssertEqual(EyevueTryList.toggled("pair", in: ["photo"]), ["pair", "photo"])
        XCTAssertEqual(EyevueTryList.toggled("photo", in: ["photo"]), [])
        XCTAssertEqual(Set(EyevueTryList.items.map(\.id)).count, EyevueTryList.items.count)
    }
}
