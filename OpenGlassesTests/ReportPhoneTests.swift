import CryptoKit
import XCTest
@testable import OpenGlasses

/// Plan NO decision 4 — which phones reports treat as a company's. Every company here is invented,
/// and each manager runs over its own seams: no preferences, licence or profile of this device.
@MainActor
final class ReportPhoneTests: XCTestCase {

    private let key = Curve25519.Signing.PrivateKey()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    private var publicKey: String { key.publicKey.rawRepresentation.base64EncodedString() }
    private var privateKey: String { key.rawRepresentation.base64EncodedString() }

    // MARK: - Fixtures

    private func licence(expires: Date?) throws -> JobVaultPhone.Licence {
        let code = try LicenseService.makeCode(
            payload: .init(feature: LicenseService.featureId, licensee: "Northbridge Mechanical",
                           issued: now.addingTimeInterval(-90 * day), expires: expires),
            privateKeyBase64: privateKey)
        return JobVaultPhone.licence(code: code, publicKeyBase64: publicKey, now: now)
    }

    private func record(document: String, revoked: Bool? = nil) -> OrgEnrolmentRecord {
        var record = OrgEnrolmentRecord(document: document, source: .link, enrolmentId: "enrol123",
                                        enrolledAt: now, priorStartingValues: [:], wroteStartingKeys: [],
                                        activatedLicence: false)
        record.revoked = revoked
        return record
    }

    private func signedProfile() throws -> String {
        try ProfileVerification.makeDocument(
            ConfigProfile(keyId: "test-key", profileId: "northbridge", organizationName: "Northbridge Mechanical",
                          issued: now, leaseDays: 30, licenceCode: nil, settings: [:]),
            privateKeyBase64: privateKey)
    }

    private func manager(_ record: OrgEnrolmentRecord?, unreadable: Bool = false,
                         at date: Date? = nil) -> OrgProfileManager {
        let clock = date ?? now
        var seams = OrgProfileManager.Seams()
        seams.verificationKeys = ["test-key": publicKey]
        seams.licenceKey = publicKey
        seams.now = { clock }
        seams.resolvableVaultIds = { [] }
        seams.loadRecord = { record }
        seams.saveRecord = { _ in }
        seams.hasUnreadableRecord = { unreadable }
        seams.readSetting = { _ in nil }
        seams.writeSetting = { _, _ in }
        seams.activateLicence = { _ in }
        seams.storedLicenceCode = { nil }
        seams.clearLicence = {}
        seams.installEnvelope = { _, _ in }
        seams.clearEnvelope = {}
        seams.withholdLicence = { _ in }
        seams.activeJobId = { nil }
        seams.loadModels = { [] }
        seams.saveModels = { _ in true }
        seams.activeModelId = { "" }
        seams.setActiveModelId = { _ in }
        seams.forgetAdminCard = {}
        let manager = OrgProfileManager(seams: seams)
        manager.loadAtLaunch()
        return manager
    }

    private func phone(_ manager: OrgProfileManager, licence: JobVaultPhone.Licence = .none,
                       departure: OrgDeparture? = nil, departureIsUnreadable: Bool = false) -> ReportPhone {
        ReportPhone(manager: manager, licence: licence, departure: departure,
                    departureIsUnreadable: departureIsUnreadable)
    }

    private func departure(settled: Bool) -> OrgDeparture {
        OrgDeparture(organizationName: "Northbridge Mechanical", enrolmentId: "enrol123", reason: .removed,
                     startedAt: now, eraseBy: now.addingTimeInterval(30 * day), sessionIds: [],
                     settledAt: settled ? now : nil)
    }

    // MARK: - Each kind of phone

    func testAPersonalPhoneIsNotACompanys() {
        XCTAssertFalse(phone(manager(nil)).isCompany)
    }

    func testEveryStoredEnrolmentCounts() throws {
        let inForce = manager(record(document: try signedProfile()))
        XCTAssertTrue(inForce.isManaged, "the fixture's profile must be in force")
        XCTAssertTrue(phone(inForce).isCompany)

        let lapsed = manager(record(document: try signedProfile()), at: now.addingTimeInterval(120 * day))
        XCTAssertTrue(lapsed.contentLocked, "the fixture's enrolment must have lapsed")
        XCTAssertTrue(phone(lapsed).isCompany)

        let unverifiable = manager(record(document: "not.a-profile"))
        XCTAssertFalse(unverifiable.isManaged)
        XCTAssertNotNil(unverifiable.loadProblem, "the fixture's profile must not verify")
        XCTAssertTrue(phone(unverifiable).isCompany)

        let undecodable = manager(nil, unreadable: true)
        XCTAssertNil(undecodable.record)
        XCTAssertTrue(phone(undecodable).isCompany)

        // Plan NN's rule for vaults stops counting a revoked enrolment. This one doesn't.
        let revoked = manager(record(document: "not.a-profile", revoked: true))
        XCTAssertFalse(revoked.hasEnrolment)
        XCTAssertTrue(phone(revoked).isCompany)
    }

    func testEverySignedCodeCountsEvenExpiredBesideAPurchase() throws {
        let none = manager(nil)
        XCTAssertTrue(phone(none, licence: try licence(expires: nil)).isCompany)
        XCTAssertTrue(phone(none, licence: try licence(expires: now.addingTimeInterval(day))).isCompany)

        let expired = try licence(expires: now.addingTimeInterval(-day))
        XCTAssertEqual(expired, .expired)
        XCTAssertTrue(phone(none, licence: expired).isCompany)
        // A purchase changes Plan NN's answer, and has no way into this one.
        XCTAssertEqual(JobVaultPhone(isEnrolled: false, licence: expired, hasPersonalPurchase: true).kind, .solo)
        XCTAssertEqual(Set(Mirror(reflecting: phone(none, licence: expired)).children.compactMap(\.label)),
                       ["hasStoredEnrolment", "licence", "departureIsPending"])

        XCTAssertFalse(phone(none, licence: JobVaultPhone.licence(code: "made.up", publicKeyBase64: publicKey, now: now))
            .isCompany, "a code nobody signed counts for nothing")
    }

    func testADepartureCountsUntilItIsFinished() {
        XCTAssertTrue(phone(manager(nil), departure: departure(settled: false)).isCompany)
        XCTAssertFalse(phone(manager(nil), departure: departure(settled: true)).isCompany)
        XCTAssertTrue(phone(manager(nil), departureIsUnreadable: true).isCompany,
                      "one that can't be read might not be finished")
    }

    // MARK: - Removing a code

    /// The second sentence only where it's true.
    func testRemovingACodeSaysWhatThatChangesOnlyWhereItDoes() {
        let stays = "Earlier jobs stay on this phone."
        let both = stays + " After the code is removed, reports that include them can be addressed to the app's developer."
        for licence in [JobVaultPhone.Licence.inForce, .expired] {
            XCTAssertEqual(ReportPhone(licence: licence).licenceRemovalMessage(medicalCompliance: false), both)
            XCTAssertEqual(ReportPhone(licence: licence).licenceRemovalMessage(medicalCompliance: true), stays)
            XCTAssertEqual(ReportPhone(hasStoredEnrolment: true, licence: licence)
                .licenceRemovalMessage(medicalCompliance: false), stays, "it stays a company phone")
            XCTAssertEqual(ReportPhone(licence: licence, departureIsPending: true)
                .licenceRemovalMessage(medicalCompliance: false), stays, "it stays a company phone")
        }
        XCTAssertEqual(ReportPhone().licenceRemovalMessage(medicalCompliance: false), stays,
                       "a code that didn't verify wasn't keeping anything from the developer")
    }

    /// A source check: every button that removes a code is the one that asks first, and Settings
    /// shows it for an expired code when Field Assist is unlocked another way.
    func testEveryButtonThatRemovesACodeAsksFirst() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App")
        let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(paths.count, 100)
        var found: [String: Int] = [:]
        for path in paths {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            let parts = text.components(separatedBy: "license.clear()")
            for before in parts.dropLast() {
                found[path, default: 0] += 1
                XCTAssertTrue(before.suffix(120).contains("RemoveLicenceCodeButton"),
                              "\(path) removes a code without asking: \(before.suffix(120))")
            }
            XCTAssertFalse(text.contains("LicenseService.shared.clear()"), path)
        }
        XCTAssertEqual(found, ["Views/FieldAssistSettingsView.swift": 2, "Views/OnboardingView.swift": 1])

        let settings = try String(contentsOf: root.appendingPathComponent("Views/FieldAssistSettingsView.swift"),
                                  encoding: .utf8)
        XCTAssertTrue(settings.contains(
            "let codeHasExpired = license.activeLicense == nil && ReportPhone.current.licence == .expired"))
        XCTAssertTrue(settings.contains("if license.activeLicense != nil || codeHasExpired {"))
    }
}
