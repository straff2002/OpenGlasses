import AVFoundation
import CoreLocation
import HomeKit
import Speech
import XCTest
@testable import OpenGlasses
#if !AVENKIN_PHONE_ONLY
import CoreBluetooth
import MWDATCore
#endif

/// What setup says is true at the moment it is heard: a key the provider refuses is never called
/// accepted, a permission is reported as iOS reports it, and a Meta AI step that didn't finish
/// names its cause and the button that tries again.
final class SetupSaysWhatIsTrueTests: XCTestCase {

    // MARK: - The key check

    private let twoModels = Data(#"{"data":[{"id":"gpt-a"},{"id":"gpt-b"}]}"#.utf8)

    private func outcome(status: Int, body: Data) -> KeyCheckOutcome {
        outcome(.success((statusCode: status, data: body)))
    }

    private func outcome(_ answer: ModelFetcher.ListingAnswer) -> KeyCheckOutcome {
        KeyCheckOutcome(ModelFetcher.listing(from: answer) { data in
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = json["data"] as? [[String: Any]] else { return nil }
            return ModelFetcher.openAICompatibleModels(rows, provider: .openai)
        })
    }

    func testAListedKeyIsAccepted() {
        let result = outcome(status: 200, body: twoModels)
        XCTAssertEqual(result, .accepted(models: 2))
        XCTAssertTrue(result.keepsKey)
        XCTAssertEqual(result.spokenLine(provider: "OpenAI"), "Key accepted. 2 models available.")
    }

    func testAnEmptyListFromAProviderThatAnsweredIsStillAccepted() {
        let result = outcome(status: 200, body: Data(#"{"data":[]}"#.utf8))
        XCTAssertEqual(result, .accepted(models: 0))
        XCTAssertEqual(result.spokenLine(provider: "OpenAI"), "Key accepted")
    }

    func testARefusedKeyIsNotAccepted() {
        for status in [401, 403] {
            let result = outcome(status: status, body: Data())
            XCTAssertEqual(result, .refused, "\(status)")
            XCTAssertFalse(result.keepsKey, "\(status)")
            let line = result.spokenLine(provider: "OpenAI")
            XCTAssertTrue(line.hasPrefix("OpenAI refused this key"), line)
            XCTAssertFalse(line.contains("accepted"), line)
        }
    }

    /// No answer about the key: a server error, a rate limit, no network, or a page that isn't JSON.
    func testAKeyNobodyCouldCheckIsKeptAndSaidToBeUnchecked() {
        let answers: [(String, KeyCheckOutcome)] = [
            ("500", outcome(status: 500, body: Data())),
            ("429", outcome(status: 429, body: Data())),
            ("404", outcome(status: 404, body: Data())),
            ("network error", outcome(.failure(URLError(.notConnectedToInternet)))),
            ("timeout", outcome(.failure(URLError(.timedOut)))),
            ("not JSON", outcome(status: 200, body: Data("<html>".utf8))),
            ("no list in it", outcome(status: 200, body: Data("{}".utf8))),
        ]
        for (name, result) in answers {
            XCTAssertEqual(result, .notChecked, name)
            XCTAssertTrue(result.keepsKey, name)
            let line = result.spokenLine(provider: "OpenAI")
            XCTAssertTrue(line.contains("saved") && line.contains("couldn't be checked"), line)
            XCTAssertFalse(line.contains("accepted"), line)
        }
    }

    /// Gemini answers a wrong key with 400, and says so in the body.
    func testGeminisWrongKeyAnswerIsARefusal() {
        let wrongKey = Data(#"{"error":{"code":400,"details":[{"reason":"API_KEY_INVALID"}]}}"#.utf8)
        XCTAssertEqual(ModelFetcher.listingOutcome(statusCode: 400, data: wrongKey), .refused)
        XCTAssertEqual(ModelFetcher.listingOutcome(statusCode: 400), .couldNotCheck)
    }

    func testAChatGPTSignInWhoseListDidNotLoadSaysSo() {
        let loaded = ModelFetcher.RemoteModel(id: "gpt-a", name: "A")
        XCTAssertNil(KeyCheckOutcome(ModelFetcher.listing(from: .models([loaded]))).signInNote)

        let failures: [(ModelFetcher.ChatGPTCatalogResult, KeyCheckOutcome)] = [
            (.emptyCatalog, .accepted(models: 0)),
            (.httpError(401), .refused),
            (.httpError(500), .notChecked),
            (.networkError("offline"), .notChecked),
            (.tokenUnavailable(signedIn: true), .notChecked),
        ]
        for (result, expected) in failures {
            let check = KeyCheckOutcome(ModelFetcher.listing(from: result))
            XCTAssertEqual(check, expected)
            XCTAssertNotNil(check.signInNote)
        }
    }

    /// A source check: setup takes its answer from the outcome, and an empty list on its own no
    /// longer makes a key valid.
    func testSetupDoesNotTakeAnEmptyListForAnAcceptedKey() throws {
        let text = try XCTUnwrap(SourceTree.appSource("App/Views/OnboardingView.swift")).text
        let start = try XCTUnwrap(text.range(of: "private func validateKey()"))
        let end = try XCTUnwrap(text.range(of: "private func markChatGPTConnected()"))
        let check = String(text[start.lowerBound..<end.lowerBound])

        XCTAssertTrue(check.contains("ModelFetcher.fetchModelsResult("))
        XCTAssertFalse(check.contains("ModelFetcher.fetchModels("), "that call can't say why a list is empty")
        XCTAssertTrue(check.contains("KeyCheckOutcome(listing)"))
        XCTAssertFalse(check.contains("if models.isEmpty"))
        let refusal = try XCTUnwrap(check.range(of: "case .refused:"))
        let next = try XCTUnwrap(check.range(of: "case .notChecked:"))
        XCTAssertLessThan(refusal.lowerBound, next.lowerBound)
        let refused = String(check[refusal.lowerBound..<next.lowerBound])
        XCTAssertFalse(refused.contains("keyValid = true"), "a refused key is not valid")
        XCTAssertTrue(refused.contains("keyFieldFocused = true"), "VoiceOver goes back to the field")
    }

    // MARK: - Permissions

    func testMicrophoneAndCameraStatusesAreReadAsIOSReportsThem() {
        XCTAssertEqual(SetupPermission.Status(AVAuthorizationStatus.authorized), .allowed)
        XCTAssertEqual(SetupPermission.Status(AVAuthorizationStatus.denied), .refused)
        XCTAssertEqual(SetupPermission.Status(AVAuthorizationStatus.restricted), .restricted)
        XCTAssertEqual(SetupPermission.Status(AVAuthorizationStatus.notDetermined), .notAnswered)
    }

    func testSpeechStatusesAreReadAsIOSReportsThem() {
        XCTAssertEqual(SetupPermission.Status(SFSpeechRecognizerAuthorizationStatus.authorized), .allowed)
        XCTAssertEqual(SetupPermission.Status(SFSpeechRecognizerAuthorizationStatus.denied), .refused)
        XCTAssertEqual(SetupPermission.Status(SFSpeechRecognizerAuthorizationStatus.restricted), .restricted)
        XCTAssertEqual(SetupPermission.Status(SFSpeechRecognizerAuthorizationStatus.notDetermined), .notAnswered)
    }

    func testLocationStatusesAreReadAsIOSReportsThem() {
        XCTAssertEqual(SetupPermission.Status(CLAuthorizationStatus.authorizedWhenInUse), .allowed)
        XCTAssertEqual(SetupPermission.Status(CLAuthorizationStatus.authorizedAlways), .allowed)
        XCTAssertEqual(SetupPermission.Status(CLAuthorizationStatus.denied), .refused)
        XCTAssertEqual(SetupPermission.Status(CLAuthorizationStatus.restricted), .restricted)
        XCTAssertEqual(SetupPermission.Status(CLAuthorizationStatus.notDetermined), .notAnswered,
                       "a slow answer is not a refusal")
    }

    func testHomeDataIsNeverAssumedAllowed() {
        XCTAssertEqual(SetupPermission.Status(home: nil), .notAnswered)
        XCTAssertEqual(SetupPermission.Status(home: []), .notAnswered)
        XCTAssertEqual(SetupPermission.Status(home: [.determined]), .refused)
        XCTAssertEqual(SetupPermission.Status(home: [.determined, .restricted]), .restricted)
        XCTAssertEqual(SetupPermission.Status(home: [.determined, .authorized]), .allowed)
    }

    #if !AVENKIN_PHONE_ONLY
    func testBluetoothIsReadyOnlyWhenItWasSetUp() {
        for authorization in [CBManagerAuthorization.allowedAlways, .notDetermined, .denied, .restricted] {
            XCTAssertEqual(SetupPermission.Status(bluetooth: authorization, configured: false, setupFailed: true),
                           .unavailable)
            XCTAssertEqual(SetupPermission.Status(bluetooth: authorization, configured: false, setupFailed: false),
                           .notAnswered)
        }
        XCTAssertEqual(SetupPermission.Status(bluetooth: .allowedAlways, configured: true, setupFailed: false), .allowed)
        XCTAssertEqual(SetupPermission.Status(bluetooth: .notDetermined, configured: true, setupFailed: false), .allowed)
        XCTAssertEqual(SetupPermission.Status(bluetooth: .denied, configured: true, setupFailed: false), .refused)
        XCTAssertEqual(SetupPermission.Status(bluetooth: .restricted, configured: true, setupFailed: false), .restricted)
    }
    #endif

    func testOnlyAnAllowedPermissionIsSaidToBeGrantedOrReady() {
        for permission in SetupPermission.allCases {
            for status in SetupPermission.Status.allCases {
                let line = permission.line(for: status)
                XCTAssertTrue(line.contains(permission.spokenName), line)
                let saysYes = line.hasSuffix("access granted") || line.hasSuffix("is ready")
                XCTAssertEqual(saysYes, status == .allowed, line)
                XCTAssertEqual(line.contains("Open Settings button"), status.isChangedInSettings,
                               "the line and the row offer the same way on: \(line)")
            }
        }
    }

    func testThePermissionLines() {
        XCTAssertEqual(SetupPermission.location.line(for: .allowed), "Location access granted")
        XCTAssertEqual(SetupPermission.bluetooth.line(for: .allowed), "Bluetooth is ready")
        XCTAssertTrue(SetupPermission.bluetooth.line(for: .unavailable).hasPrefix("Bluetooth couldn't be set up"))
        XCTAssertTrue(SetupPermission.homeData.line(for: .refused).hasPrefix("Home data access not granted"))
        XCTAssertTrue(SetupPermission.location.line(for: .notAnswered).contains("Grant button"))
    }

    // MARK: - Meta AI

    #if !AVENKIN_PHONE_ONLY
    private let everyReading: [GlassesReachability] = [
        GlassesReachability(registration: .notRegistered),
        GlassesReachability(registration: .registering),
        GlassesReachability(registration: .registered, permission: .notGranted),
        GlassesReachability(registration: .registered, permission: .granted),
        GlassesReachability(registration: .registered, links: [.disconnected], permission: .granted),
        GlassesReachability(registration: .registered, links: [.connecting], permission: .granted),
        GlassesReachability(registration: .registered, links: [.connected], permission: .granted),
    ]

    func testEveryFailureLineNamesTheButtonAsItIsLabelled() {
        XCTAssertEqual(SetupMetaAI.buttonLabel, "Grant Meta AI Integration access")
        XCTAssertEqual(Set(everyReading.map { "\($0.diagnosis)" }).count,
                       GlassesReachabilityDiagnosis.allCases.count, "every reading is covered")
        for reading in everyReading {
            let line = SetupMetaAI.failureLine(reachability: reading, status: "Not connected")
            XCTAssertTrue(line.hasSuffix("To try again, use \(SetupMetaAI.buttonLabel)."), line)
            XCTAssertFalse(line.contains("tap Connect"), line)
        }
    }

    func testAFailureLineCarriesTheSpecificCause() {
        let notAdded = GlassesReachability(registration: .notRegistered)
        let notInstalled = RegistrationFlow.registrationErrorMessage(.metaAINotInstalled)
        XCTAssertTrue(SetupMetaAI.failureLine(reachability: notAdded, status: notInstalled).hasPrefix(notInstalled))

        XCTAssertTrue(SetupMetaAI.failureLine(reachability: notAdded, status: "No reason given")
            .hasPrefix("No reason given. To try again"), "a cause with no full stop gets one")
    }

    /// Setup told someone Meta had refused to "Approve it in the Meta AI app", which they can't.
    func testARefusalInSetupReadsAsItDoesOnEveryOtherScreen() {
        let published = RegistrationFlow.publishedBundleID
        let statuses = ["", GlassesConnectionService.restingStatus, RegistrationFlow.approvalTimedOutStatus(),
                        RegistrationFlow.registrationErrorMessage(.unauthorized, bundleID: published)]
        for registration in [GlassesRegistration.notRegistered, .registering] {
            let reading = GlassesReachability(registration: registration)
            for status in statuses {
                let line = SetupMetaAI.failureLine(reachability: reading, status: status, bundleID: published)
                XCTAssertTrue(line.hasPrefix(RegistrationFlow.notApprovedMessage()), line)
                XCTAssertFalse(line.contains(RegistrationFlow.approvalTimedOutStatus()), line)
            }
        }
    }

    /// Another build's own diagnosis, and a bad configuration, still come through.
    func testAnotherBuildKeepsItsOwnReason() {
        let notAdded = GlassesReachability(registration: .notRegistered)
        let other = "com.example.fork"
        let timedOut = RegistrationFlow.approvalTimedOutStatus()
        XCTAssertTrue(SetupMetaAI.failureLine(reachability: notAdded, status: timedOut, bundleID: other)
            .contains("AppLink domain"))

        let placeholder = MWDATConfigCheck.Status.placeholder(key: "MetaAppID")
        let problem = MWDATConfigCheck.message(for: placeholder) ?? "missing"
        XCTAssertTrue(SetupMetaAI.failureLine(reachability: notAdded, status: timedOut,
                                              configStatus: placeholder, bundleID: other).hasPrefix(problem))

        let refused = RegistrationFlow.registrationErrorMessage(.unauthorized, bundleID: other)
        XCTAssertTrue(SetupMetaAI.failureLine(reachability: notAdded, status: refused, bundleID: other)
            .hasPrefix(refused))
    }

    func testTheCameraAnswerIsSaidOnceMetaAIHasApproved() {
        let allowed = GlassesReachability(registration: .registered, permission: .granted)
        XCTAssertNil(SetupMetaAI.cameraProblem(allowed))
        XCTAssertEqual(SetupMetaAI.connectedLine(allowed), "Meta AI connected. Camera access is allowed.")

        let listed = GlassesReachability(registration: .registered, links: [.disconnected])
        XCTAssertNil(SetupMetaAI.cameraProblem(listed), "Meta AI lists a pair only once the camera is allowed")

        for permission in [GlassesCameraPermission.notChecked, .notGranted, .declined, .phoneCameraDenied] {
            let reading = GlassesReachability(registration: .registered, permission: permission)
            let line = SetupMetaAI.connectedLine(reading)
            XCTAssertFalse(line.contains("Camera access is allowed"), line)
            XCTAssertTrue(line.contains("Settings"), "it says where to allow it: \(line)")
        }
    }

    func testAListedPairIsPastRegistration() {
        let nothing = GlassesReachability(registration: .notRegistered)
        XCTAssertFalse(SetupMetaAI.isRegistered(stateRaw: 2, reachability: nothing))
        XCTAssertTrue(SetupMetaAI.isRegistered(stateRaw: 3, reachability: nothing))
        XCTAssertTrue(SetupMetaAI.isRegistered(
            stateRaw: 2, reachability: GlassesReachability(registration: .registering, links: [.connected])))
    }

    /// A source check: the row's title and button read the constants the sentences read.
    func testTheRowAndItsSentenceShareOneLabel() throws {
        let text = try XCTUnwrap(SourceTree.appSource("App/Views/OnboardingView.swift")).text
        XCTAssertTrue(text.contains("title: SetupMetaAI.rowTitle"))
        XCTAssertTrue(text.contains(".accessibilityLabel(SetupPermission.grantLabel(for: title))"))
        XCTAssertFalse(text.contains("tap Connect again"))
    }
    #endif

    // MARK: - Spoken lines

    func testTheKeyFieldIsNamedForItsProvider() {
        XCTAssertEqual(SetupSpeech.keyFieldName(provider: "OpenAI"), "API key for OpenAI")
    }

    func testPasteSaysTheLengthOnly() {
        XCTAssertEqual(SetupSpeech.pasted(characters: 51), "Pasted, 51 characters")
        XCTAssertEqual(SetupSpeech.pasted(characters: 0), "Nothing to paste")
    }
}
