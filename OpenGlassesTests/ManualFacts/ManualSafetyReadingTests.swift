import XCTest
@testable import OpenGlasses

/// Plan MV P1: safety notes read in full once a job, on a real job with the installed example vault
/// and a player that ends however the test says (owner, 2026-12-01).
@MainActor
final class ManualSafetyReadingTests: XCTestCase {

    private static let vaultID = "mv_safety_readings"
    private var root: URL!
    private var entitlement: FieldAssistEntitlementProvider!
    private var wasFieldAssistOn: Any?
    private var wasOn: Any?

    private let turn = "What should the manifold be on low fire, natural gas?"
    private let reminder = "safety notes still apply."

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SafetyReadings-\(UUID().uuidString)",
                                                                             isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        wasFieldAssistOn = UserDefaults.standard.object(forKey: "fieldAssistEnabled")
        wasOn = UserDefaults.standard.object(forKey: "manualFactsEnabled")
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        Config.manualFactsEnabled = true
        entitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        VaultImporter.uninstall(id: Self.vaultID)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        try? FileManager.default.removeItem(at: root)
        for (key, value) in [("fieldAssistEnabled", wasFieldAssistOn), ("manualFactsEnabled", wasOn)] {
            if let value {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        EntitlementTestScope.restore(entitlement)
        super.tearDown()
    }

    private func job(on model: String? = "090XV60C") throws -> FieldSessionService {
        let folder = root.appendingPathComponent("vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: ManualFactSupport.lennoxDirectory, to: folder)
        let url = folder.appendingPathComponent("manifest.json")
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        manifest["id"] = Self.vaultID
        manifest["documents"] = [[String: Any]]()
        try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys]).write(to: url)
        _ = try VaultImporter.install(from: folder)
        VaultRegistry.shared.reloadUserManifests()
        VaultRegistry.shared.resetCache()
        let service = FieldSessionService(sessionsRoot: root.appendingPathComponent("sessions", isDirectory: true))
        _ = try service.startSession(vaultId: Self.vaultID, assetId: nil, jobReference: "1005")
        if let model { service.setEquipment(try ManualFactSupport.lennoxUnit(model)) }
        return service
    }

    // MARK: - Saying one

    private struct Watch: PlaybackWatching {
        var isUnbroken = true
        func end() -> Bool { isUnbroken }
    }

    private struct Said {
        let text: String
        let written: String
        let cardShown: Bool
        var isInFull: Bool { text == written }
    }

    /// Say `reply` with a player that ends as `outcome`. `whilePlaying` runs before it does.
    private func say(_ reply: ManualReply, isShown: Bool = true, outcome: SpeechDeliveryOutcome = .completed,
                     isUnbroken: Bool = true, in service: FieldSessionService,
                     whilePlaying: () throws -> Void = {}) async -> Said {
        var text = "", cardShown = false
        var failure: Error?
        _ = await ManualReplySpeaker.say(
            reply.text, reply: reply, isShown: isShown, session: service, watch: { Watch(isUnbroken: isUnbroken) },
            showWhole: { cardShown = true },
            play: {
                text = $0
                do { try whilePlaying() } catch { failure = error }
                return outcome
            })
        XCTAssertNil(failure)
        return Said(text: text, written: reply.text, cardShown: cardShown)
    }

    private func value(_ service: FieldSessionService, _ said: String? = nil) throws -> ManualReply {
        try XCTUnwrap(service.factReplyWithoutModel(said ?? turn, turn: 1))
    }

    // MARK: - Once a job

    func testInFullOnceThenAReminderWithEveryCardStillWritten() async throws {
        let service = try job()
        let first = await say(try value(service), in: service)
        XCTAssertTrue(first.isInFull)
        XCTAssertFalse(first.cardShown)
        let reply = try value(service)
        let next = await say(reply, in: service)
        XCTAssertTrue(next.text.contains(reminder), next.text)
        XCTAssertTrue(next.cardShown, "the glasses have all of it, too")
        for piece in ["manifold pressure 0.30 to 0.85", "Table 39, service manual page 67.", "Valid 0\u{2013}7,500"] {
            XCTAssertTrue(next.text.contains(piece), piece)
        }
        let notes = try XCTUnwrap(reply.notes.first)
        XCTAssertFalse(notes.text.isEmpty)
        XCTAssertTrue(next.written.contains(notes.text), "every card is saved and shown")
        XCTAssertEqual(next.written, first.written)
        // The high fire value has the same cards, so it's a reminder too.
        let high = await say(try value(service, "What should the manifold be on high fire, natural gas?"), in: service)
        XCTAssertFalse(high.isInFull)
    }

    func testAnythingButAWholeReadingIsReadInFullAgain() async throws {
        let outcomes: [SpeechDeliveryOutcome] = [
            .interrupted(by: .bargeIn), .interrupted(by: .stop), .interrupted(by: .newUtterance),
            .suppressed(reason: .muted), .suppressed(reason: .noRoute), .suppressed(reason: .routeHeld),
            .failed(reason: "not every part played"), .failed(reason: "no engine spoke it"),
        ]
        let service = try job()
        for outcome in outcomes {
            let said = await say(try value(service), outcome: outcome, in: service)
            XCTAssertTrue(said.isInFull, outcome.token)
        }
        let broken = await say(try value(service), isUnbroken: false, in: service)
        XCTAssertTrue(broken.isInFull)
        XCTAssertEqual(service.safetyReadings, ManualSafetyReadings())
        // Making, saving or keeping a reply, and a typed turn that says nothing, count for nothing.
        service.noteGiven(try value(service))
        _ = service.speech(for: try value(service).text, reply: try value(service), isShown: true)
        let heard = await say(try value(service), in: service)
        XCTAssertTrue(heard.isInFull, "still the first")
        let next = await say(try value(service), in: service)
        XCTAssertFalse(next.isInFull)
    }

    func testACancelledTurnsReadingNeverCounts() async throws {
        let service = try job()
        let reply = try value(service)
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = await self.say(reply, in: service)
        }.value
        XCTAssertEqual(service.safetyReadings, ManualSafetyReadings())
    }

    func testAReplyNotInTheChatIsReadInFull() async throws {
        let service = try job()
        _ = await say(try value(service), in: service)
        let hidden = await say(try value(service), isShown: false, in: service)
        XCTAssertTrue(hidden.isInFull)
        XCTAssertFalse(hidden.cardShown)
    }

    // MARK: - Reset

    func testANewUnitANextOfTheSameAndGoingBackAreReadAgain() async throws {
        let service = try job()
        _ = await say(try value(service), in: service)
        service.setEquipment(try ManualFactSupport.lennoxUnit("070XV36B"))
        let other = await say(try value(service), in: service)
        XCTAssertTrue(other.isInFull)
        service.setEquipment(try ManualFactSupport.lennoxUnit("090XV60C"))
        let back = await say(try value(service), in: service)
        XCTAssertTrue(back.isInFull)
    }

    func testAResumedJobIsReadAgain() async throws {
        let service = try job()
        _ = await say(try value(service), in: service)
        _ = try service.pauseSession()
        _ = try service.resumeSession()
        let resumed = await say(try value(service), in: service)
        XCTAssertTrue(resumed.isInFull)
    }

    func testEditedTextAndANewJobAreReadAgain() async throws {
        let service = try job()
        _ = await say(try value(service), in: service)
        let store = try XCTUnwrap(service.activeVault)
        let edited = try store.write("parts.md", contents: "# Parts\n\nEdited on the phone.\n")
        defer { try? FileManager.default.removeItem(at: edited) }
        let after = await say(try value(service), in: service)
        XCTAssertTrue(after.isInFull)
        _ = try service.endSession()
        XCTAssertNil(service.safetyPlace())
        _ = try service.startSession(vaultId: Self.vaultID, assetId: nil, jobReference: "1006")
        service.setEquipment(try ManualFactSupport.lennoxUnit("090XV60C"))
        let next = await say(try value(service), in: service)
        XCTAssertTrue(next.isInFull)
        // Nothing of it is on disk for a relaunch to find.
        let relaunched = FieldSessionService(sessionsRoot: root.appendingPathComponent("sessions", isDirectory: true))
        XCTAssertEqual(relaunched.safetyReadings, ManualSafetyReadings())
    }

    func testAResultThatComesBackLateCountsForNothing() async throws {
        let changes: [(FieldSessionService) throws -> Void] = [
            { _ = try $0.endSession() },
            { _ = try $0.endSession(); _ = try $0.startSession(vaultId: Self.vaultID, assetId: nil, jobReference: "2") },
            { $0.setEquipment(try ManualFactSupport.lennoxUnit("070XV36B")) },
            { service in
                service.setEquipment(try ManualFactSupport.lennoxUnit("070XV36B"))
                service.setEquipment(try ManualFactSupport.lennoxUnit("090XV60C"))
            },
            { _ = try $0.pauseSession(); _ = try $0.resumeSession() },
            { _ in Config.manualFactsEnabled = false },
        ]
        for (index, change) in changes.enumerated() {
            Config.manualFactsEnabled = true
            let service = try job()
            let reply = try value(service)
            let said = await say(reply, in: service, whilePlaying: { try change(service) })
            XCTAssertTrue(said.isInFull)
            XCTAssertEqual(service.safetyReadings, ManualSafetyReadings(), "\(index)")
            if service.activeSession != nil { _ = try service.endSession() }
        }
    }

    // MARK: - When nothing can count

    func testWithNoCertainUnitAndForAnotherModelItIsAlwaysRead() async throws {
        let service = try job(on: nil)
        let question = "what's the gas line pressure for natural gas"
        for _ in 0..<2 {
            let reply = try XCTUnwrap(service.lookUpFact(said: question, turn: 1)).reply
            XCTAssertFalse(reply.notes.isEmpty)
            XCTAssertNil(reply.notes.first?.place?.unit)
            let said = await say(reply, in: service)
            XCTAssertTrue(said.isInFull)
        }
        service.setEquipment(try ManualFactSupport.lennoxUnit("090XV60C"))
        for _ in 0..<2 {
            let other = try XCTUnwrap(service.lookUpFact(
                said: "low fire manifold on natural gas on the 070XV36B", turn: 2)).reply
            XCTAssertNotNil(other.notes.first)
            let said = await say(other, in: service)
            XCTAssertTrue(said.isInFull, "a value for another model than the job's unit")
        }
        XCTAssertEqual(service.safetyReadings, ManualSafetyReadings())
    }

    func testAReplyWithoutItsPiecesIsReadInFull() async throws {
        let service = try job()
        _ = await say(try value(service), in: service)
        let reply = try value(service)
        let lost: [(String, ManualReply?)] = [(reply.text, nil), (reply.text + "\n\nThe job is closed.", reply)]
        for (written, pieces) in lost {
            var text = ""
            _ = await ManualReplySpeaker.say(written, reply: pieces, isShown: true, session: service, watch: { Watch() },
                                             showWhole: { XCTFail("not shortened") },
                                             play: { text = $0; return .completed })
            XCTAssertEqual(text, written)
        }
    }

    // MARK: - Asking for them

    func testReadTheSafetyNotesReadsEveryCardWhateverWasHeard() async throws {
        let service = try job()
        XCTAssertNil(service.safetyNotesReply(to: "read the safety notes"), "nothing to read yet")
        let reply = try value(service)
        service.noteGiven(reply)
        _ = await say(reply, in: service)
        let asked = try XCTUnwrap(service.factReplyWithoutModel("read the gas safety notes", turn: 2))
        XCTAssertEqual(asked.text, try XCTUnwrap(reply.notes.first).text)
        let said = await say(asked, in: service)
        XCTAssertTrue(said.isInFull)
        // A value with no notes in between changes nothing, and a question has none.
        service.noteGiven(ManualReply("Natural gas or LP?"))
        XCTAssertNotNil(service.safetyNotesReply(to: "read the safety notes"))
        for other in ["read the notes", "read them", "read the safety notes and end the job",
                      "read the refrigerant safety notes"] {
            XCTAssertNil(service.safetyNotesReply(to: other), other)
        }
        _ = try service.pauseSession()
        XCTAssertNil(service.safetyNotesReply(to: "read the safety notes"))
        _ = try service.resumeSession()
        XCTAssertNotNil(service.safetyNotesReply(to: "read the safety notes"))
        Config.manualFactsEnabled = false
        XCTAssertNil(service.safetyNotesReply(to: "read the safety notes"))
        Config.manualFactsEnabled = true
        _ = try service.endSession()
        XCTAssertNil(service.lastSafetyNotes)
        _ = try service.startSession(vaultId: Self.vaultID, assetId: nil, jobReference: "1006")
        XCTAssertNil(service.safetyNotesReply(to: "read the safety notes"), "another job's")
    }

    func testTheSwitchOffSaysAnyReplyAsItIsAndCountsNothing() async throws {
        let service = try job()
        let reply = try value(service)
        _ = await say(reply, in: service)
        Config.manualFactsEnabled = false
        let off = await say(reply, in: service)
        XCTAssertTrue(off.isInFull)
        let plain = await say(ManualReply("Hello."), in: service)
        XCTAssertEqual(plain.text, "Hello.")
    }
}
