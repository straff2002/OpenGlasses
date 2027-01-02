import CoreLocation
import MapKit
import XCTest
@testable import OpenGlasses

/// Medical Compliance's Local LLM Only covers the requests iOS makes to Apple for the app: speech,
/// place search, directions, addresses and map tiles. Every place is invented.
@MainActor
final class MedicalSystemRequestGuardTests: XCTestCase {

    private var savedMode: (() -> MedicalEgressGuard.Mode)!

    override func setUp() {
        super.setUp()
        savedMode = MedicalEgressGuard.currentMode
    }

    override func tearDown() {
        MedicalEgressGuard.currentMode = savedMode
        super.tearDown()
    }

    private func setMode(_ mode: MedicalEgressGuard.Mode) {
        MedicalEgressGuard.currentMode = { mode }
    }

    private static let notEnforcing: [MedicalEgressGuard.Mode] = [
        .off, .init(hipaaMode: true, localOnly: false), .init(hipaaMode: false, localOnly: true),
    ]

    // MARK: - The rule

    func testEveryRequestIsRefusedOnlyWhenBothSwitchesAreOn() {
        for request in SystemRequest.allCases {
            XCTAssertEqual(MedicalSystemRequestGuard.decide(request, mode: .localOnly), SystemRequestRefusal(request: request))
            for mode in Self.notEnforcing {
                XCTAssertNil(MedicalSystemRequestGuard.decide(request, mode: mode), "\(request) \(mode)")
            }
        }
    }

    func testSpeechStaysOnThePhoneOrIsRefused() {
        typealias Guard = MedicalSystemRequestGuard
        for wants in [true, false] {
            XCTAssertEqual(Guard.recognition(wantsOnDevice: wants, localeSupportsOnDevice: true, mode: .localOnly), .onDevice)
            XCTAssertEqual(Guard.recognition(wantsOnDevice: wants, localeSupportsOnDevice: false, mode: .localOnly), .refused)
        }
    }

    /// Plan LU decision 4, and the wake word's own switch: on the phone where the locale can, and
    /// Apple's servers where it can't.
    func testOutsideTheModeTheCallersChoiceStandsWhereTheLocaleCan() {
        typealias Guard = MedicalSystemRequestGuard
        for mode in Self.notEnforcing {
            XCTAssertEqual(Guard.recognition(wantsOnDevice: true, localeSupportsOnDevice: true, mode: mode), .onDevice)
            XCTAssertEqual(Guard.recognition(wantsOnDevice: true, localeSupportsOnDevice: false, mode: mode), .serverAllowed)
            XCTAssertEqual(Guard.recognition(wantsOnDevice: false, localeSupportsOnDevice: true, mode: mode), .serverAllowed)
        }
    }

    func testARefusalNamesTheMode() {
        XCTAssertEqual(SystemRequestRefusal(request: .placeSearch).localizedDescription, MedicalEgressRefusal.userMessage)
        XCTAssertEqual(SystemRequestRefusal(request: .speechRecognition).localizedDescription, SystemRequestRefusal.speechMessage)
    }

    // MARK: - Maps

    func testAddressLookUpsReturnNothing() async {
        setMode(.localOnly)
        let here = CLLocation(latitude: -36.85, longitude: 174.76)
        let place = await GeocodingHelper.reverseGeocode(here)
        XCTAssertNil(place)
        let found = await GeocodingHelper.geocodeAddress("1 Example Road")
        XCTAssertNil(found)
        let country = await GeocodingHelper.countryCode(for: here)
        XCTAssertNil(country)
    }

    func testNearbySearchRefusesBeforeItAsksForALocation() async throws {
        setMode(.localOnly)
        var asked = 0
        let tool = LocationSearchTool(seams: .init(currentLocation: { asked += 1; return nil },
                                                   search: { _ in asked += 1; return [] }))
        let reply = try await tool.execute(args: ["query": "pharmacy"])
        XCTAssertEqual(reply, MedicalEgressRefusal.userMessage)
        XCTAssertEqual(asked, 0)
    }

    func testTravelTimeRefusesBeforeItAsksForALocation() async throws {
        setMode(.localOnly)
        var asked = 0
        let tool = TravelTimeTool(seams: .init(currentLocation: { asked += 1; return nil },
                                               search: { _ in asked += 1; return [] },
                                               travelTime: { _ in asked += 1; return 60 }))
        let reply = try await tool.execute(args: ["destination": "the library"])
        XCTAssertEqual(reply, MedicalEgressRefusal.userMessage)
        XCTAssertEqual(asked, 0)
    }

    func testWalkingDirectionsAreRefusedByNameAndByCoordinate() async {
        setMode(.localOnly)
        let service = WalkingRouteService()
        var touched = 0
        service.originFix = { touched += 1; return nil }
        service.localSearch = { _ in touched += 1; return [] }
        do {
            _ = try await service.start(destination: "the library")
            XCTFail("a place search was allowed")
        } catch { XCTAssertEqual(error as? SystemRequestRefusal, .init(request: .placeSearch)) }
        do {
            _ = try await service.start(to: .init(latitude: -36.9, longitude: 174.8), label: "My car")
            XCTFail("directions were allowed")
        } catch { XCTAssertEqual(error as? SystemRequestRefusal, .init(request: .directions)) }
        XCTAssertEqual(touched, 0)
        XCTAssertEqual(service.state, .idle)
    }

    func testEmergencyNumbersComeFromThePhonesRegionAndSaySo() {
        XCTAssertEqual(EmergencyInfoTool.phoneRegionLine("NZ"),
                       "Emergency number (from the phone's region, NZ): 111 (police, ambulance, and fire). "
                       + "If you are in another country, \(EmergencyInfoTool.lastResort)")
        XCTAssertEqual(EmergencyInfoTool.phoneRegionLine("JP"),
                       "Emergency numbers (from the phone's region, JP): Police 110, Ambulance 119, Fire 119. "
                       + "If you are in another country, \(EmergencyInfoTool.lastResort)")
        XCTAssertNil(EmergencyInfoTool.phoneRegionLine("XX"))
        XCTAssertNil(EmergencyInfoTool.phoneRegionLine(nil))
    }

    // MARK: - The wake word

    private func wakeListener(onDevice: @escaping () -> Bool, started: @escaping () -> Void) -> WakeWordService {
        let service = WakeWordService()
        service.permissionOverride = { true }
        service.recognizerAvailabilityOverride = { true }
        service.audioSessionConfigureOverride = {}
        service.cleanupAudioEngineOverride = {}
        service.graphSnapshotOverride = { ListenerGraphSnapshot() }
        service.leaseHeldOverride = { false }
        service.onDeviceRecognitionSupportOverride = onDevice
        service.startRecognitionOverride = started
        return service
    }

    func testTheWakeWordOpensNoMicrophoneWhenOnlyAppleCouldHearIt() async {
        let silent = Config.silentMode
        Config.setSilentMode(false)
        defer { Config.setSilentMode(silent) }
        setMode(.localOnly)
        var supported = false
        var starts = 0
        let service = wakeListener(onDevice: { supported }, started: { starts += 1 })
        do {
            try await service.startListening()
            XCTFail("the listener started")
        } catch { XCTAssertTrue(error is SystemRequestRefusal, "\(error)") }
        XCTAssertEqual(starts, 0)
        XCTAssertFalse(service.isListening)
        XCTAssertTrue(service.recognitionRefused)

        supported = true
        do { try await service.startListening() } catch { XCTFail("\(error)") }
        XCTAssertEqual(starts, 1)
        XCTAssertFalse(service.recognitionRefused)
    }

    // MARK: - A change while something listens

    private final class FakeListener: MedicalSpeechListener {
        private(set) var heard: [Bool] = []
        func medicalLocalOnlyChanged(enforcing: Bool) { heard.append(enforcing) }
    }

    func testListenersHearEveryChangeOfTheModeAndAreNotKeptAlive() {
        let coordinator = MedicalEgressCoordinator(observing: nil)
        let listener = FakeListener()
        coordinator.register(listener: listener)
        coordinator.register(listener: listener)
        weak var released: FakeListener?
        do {
            let short = FakeListener()
            released = short
            coordinator.register(listener: short)
        }
        XCTAssertNil(released)

        setMode(.localOnly)
        coordinator.modeDidChange()
        setMode(.init(hipaaMode: false, localOnly: true))
        coordinator.modeDidChange()
        XCTAssertEqual(listener.heard, [true, false])
    }

    // MARK: - The privacy pages

    /// Local LLM Only stays switched on when Medical Compliance is turned off, and then does
    /// nothing. Both pages used to read the one switch and say nothing left the phone.
    func testTheProcessingPageReadsBothSwitches() {
        setMode(.init(hipaaMode: false, localOnly: true))
        XCTAssertFalse(ProcessingFactsProvider.current().medicalLocalOnly)
        setMode(.localOnly)
        XCTAssertTrue(ProcessingFactsProvider.current().medicalLocalOnly)
    }

    func testTheCloudServicesListIsEmptyOnlyWhileTheModeIsInForce() {
        setMode(.localOnly)
        XCTAssertTrue(CloudServiceFactsProvider.routes().isEmpty)
        setMode(.off)
        let usual = CloudServiceFactsProvider.routes().map(\.name)
        setMode(.init(hipaaMode: false, localOnly: true))
        XCTAssertEqual(CloudServiceFactsProvider.routes().map(\.name), usual)
    }

    func testThePrivacyPagesNeverReadTheOneSwitchAlone() {
        let pages = SourceTree.appSources(under: "Services/Privacy")
        XCTAssertFalse(pages.isEmpty)
        for file in pages {
            XCTAssertFalse(file.text.contains("Config.hipaaLocalOnly"), "\(file.path) must ask MedicalEgressGuard")
        }
    }

    // MARK: - Every use of Apple's frameworks asks first

    /// What makes a request, and the guard call its function has to make first. A new use fails
    /// here until it asks, or is listed below as always on the phone.
    private static let requests: [(made: String, ask: String)] = [
        ("SFSpeechAudioBufferRecognitionRequest(", "let recognition = |requiresOnDeviceRecognition = recognition == .onDevice|requiresOnDeviceRecognition = true"),
        ("SFSpeechURLRecognitionRequest(", "requiresOnDeviceRecognition = true"),
        ("MKLocalSearch(", "SystemRequestGuard.check(.placeSearch)"),
        ("MKDirections(", "SystemRequestGuard.check(.directions)"),
        ("MKReverseGeocodingRequest(", "SystemRequestGuard.allows(.addressLookup)"),
        ("MKGeocodingRequest(", "SystemRequestGuard.allows(.addressLookup)"),
        (" Map(", "SystemRequestGuard.allows(.mapTiles)"),
    ]

    /// Frameworks' other ways to ask Apple. None is used; one that appears needs a guard and a row.
    private static let unused = ["CLGeocoder(", "MKLocalSearchCompleter(", "MKMapSnapshotter(",
                                 "MKLookAroundSceneRequest(", "MKMapItemRequest(", "MKMapView("]

    func testEveryRequestInTheSourcesAsksTheGuard() {
        var seen: Set<String> = []
        let names = Self.unused + Self.requests.map(\.made)
        for file in SourceTree.appSources() where names.contains(where: file.mentions) {
            let lines = file.lines
            for (index, line) in lines.enumerated() {
                guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
                for name in Self.unused where line.contains(name) {
                    XCTFail("\(file.path):\(index + 1) uses \(name), which nothing guards")
                }
                for request in Self.requests where line.contains(request.made) {
                    seen.insert(request.made)
                    let near = lines[max(0, index - 14)...min(lines.count - 1, index + 8)].joined(separator: "\n")
                    XCTAssertTrue(request.ask.components(separatedBy: "|").contains { near.contains($0) },
                                  "\(file.path):\(index + 1) makes a request to Apple without asking MedicalSystemRequestGuard")
                }
            }
        }
        XCTAssertEqual(seen, Set(Self.requests.map(\.made)), "a request the scan looks for is no longer there")
    }
}
