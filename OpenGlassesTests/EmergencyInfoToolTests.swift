import CoreLocation
import XCTest
@testable import OpenGlasses

/// Which country's emergency number is given, and what is said when the country isn't known. The
/// look-up is a stub: a real one asks Apple over the network. Every place is a city's centre.
@MainActor
final class EmergencyInfoToolTests: XCTestCase {

    private var savedMode: (() -> MedicalEgressGuard.Mode)!

    override func setUp() {
        super.setUp()
        savedMode = MedicalEgressGuard.currentMode
        MedicalEgressGuard.currentMode = { .off }
    }

    override func tearDown() {
        MedicalEgressGuard.currentMode = savedMode
        super.tearDown()
    }

    private func reply(country: String?, phoneRegion: String?, located: Bool = true) async throws -> String {
        let here = CLLocation(latitude: -41.2889, longitude: 174.7772)
        let tool = EmergencyInfoTool(seams: .init(currentLocation: { located ? here : nil },
                                                  countryCode: { _ in country },
                                                  phoneRegion: { phoneRegion }))
        return try await tool.execute(args: [:])
    }

    func testNewZealandGives111() async throws {
        let text = try await reply(country: "NZ", phoneRegion: "US")
        XCTAssertTrue(text.contains("Emergency number (NZ): 111 (police, ambulance, and fire)"), text)
        XCTAssertFalse(text.contains("911"), text)
        XCTAssertFalse(text.contains("112"), text)
    }

    func testAustraliaGives000() async throws {
        let text = try await reply(country: "AU", phoneRegion: "NZ")
        XCTAssertTrue(text.contains("Emergency number (AU): 000 (police, ambulance, and fire)"), text)
        XCTAssertFalse(text.contains("111"), text)
    }

    func testNoCodeTakesThePhonesRegionAndSaysSo() async throws {
        for located in [true, false] {
            let text = try await reply(country: nil, phoneRegion: "NZ", located: located)
            XCTAssertTrue(text.contains("Emergency number (from the phone's region, NZ): 111"), text)
            XCTAssertTrue(text.contains("If you are in another country, \(EmergencyInfoTool.lastResort)"), text)
        }
    }

    func testNoCodeAndNoUsableRegionGivesTheLastResort() async throws {
        for region in [nil, "001"] {
            let text = try await reply(country: nil, phoneRegion: region)
            XCTAssertTrue(text.contains("I couldn't tell which country you are in, so \(EmergencyInfoTool.lastResort)"), text)
        }
    }

    /// Somewhere known to be abroad must not be given the number from home.
    func testACountryNotInTheTableNeverGetsThePhonesRegion() async throws {
        let text = try await reply(country: "CL", phoneRegion: "NZ")
        XCTAssertTrue(text.contains("I don't have the emergency number for Chile, so \(EmergencyInfoTool.lastResort)"), text)
        XCTAssertFalse(text.contains("111"), text)
    }

    func testTheLastResortNeverPromises112() {
        XCTAssertTrue(EmergencyInfoTool.lastResort.contains("but not all"))
        XCTAssertTrue(EmergencyInfoTool.lastResort.contains("Emergency SOS"))
    }

    /// MapKit answers "HK", not "CN", in Hong Kong, and "GU", not "US", in Guam.
    func testTerritoriesWithTheirOwnCodeHaveANumber() {
        for (code, number) in ["HK": "999", "MO": "999", "GU": "911", "PR": "911", "JE": "999", "AX": "112"] {
            XCTAssertEqual(EmergencyInfoTool.numbersLine(country: code, phoneRegion: nil),
                           "Emergency number (\(code)): \(number) (police, ambulance, and fire)")
        }
    }

    // MARK: - The language for a phrase

    func testAPhraseTakesTheLanguageOfTheCountry() async throws {
        let text = try await AskLocalPhraseTool(countryCode: { "JP" }).execute(args: ["intent": "Where is platform 4?"])
        XCTAssertTrue(text.contains("natural Japanese."), text)
        let unknown = try await AskLocalPhraseTool(countryCode: { nil }).execute(args: ["intent": "Where is platform 4?"])
        XCTAssertTrue(unknown.contains("natural local language."), unknown)
    }

    // MARK: - The look-up

    /// The address text ends in "New Zealand" or "Japan 100-0005", which matches no table. Only the
    /// region is a code, and only a network look-up fills it, so this reads the source.
    func testTheCountryCodeIsReadFromTheRegion() throws {
        let file = try XCTUnwrap(SourceTree.appSources(under: "Utils").first { $0.path.hasSuffix("GeocodingHelper.swift") })
        let start = try XCTUnwrap(file.text.range(of: "static func countryCode(for"))
        let body = file.text[start.lowerBound...].prefix(700)
        XCTAssertTrue(body.contains("addressRepresentations?.region?.identifier"))
        XCTAssertFalse(body.contains("fullAddress"))
    }
}
