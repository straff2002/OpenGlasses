import Combine
import XCTest
@testable import OpenGlasses

@MainActor
final class TestRokidClient: RokidClient {
    var authorized = true
    var connected = false
    var cameraAllowed = false
    var running = false
    var paused = false
    var onChange: (() -> Void)?
    var approval: ((Bool) -> Void)?
    var requests: [Bool] = []
    var callbacks = 0
    var operations: [RokidOperation] = []
    var hold = false
    var holdPhoto = false
    var reply: ((Result<Data, RokidError>) -> Void)?
    var photo = Data([0xff, 0xd8, 0xff, 0xd9])

    func authorize(camera: Bool, completion: @escaping (Bool) -> Void) {
        requests.append(camera)
        approval = completion
    }
    func handle(_ url: URL) -> Bool { callbacks += 1; return true }
    func disconnect() { connected = false; running = false; cameraAllowed = false }
    func perform(_ operation: RokidOperation, completion: @escaping (Result<Data, RokidError>) -> Void) {
        operations.append(operation)
        if hold || (holdPhoto && operation == .photo) { reply = completion; return }
        switch operation {
        case .open: running = true
        case .close: running = false
        case .update, .photo: break
        }
        completion(.success(operation == .photo ? photo : Data()))
    }

    func makeSession(camera: Bool = true, timeout: Duration = .seconds(1)) -> RokidSession {
        let session = RokidSession(client: self, timeout: timeout)
        session.connect(camera: camera)
        connected = true
        cameraAllowed = camera
        approval?(true)
        return session
    }
}

@MainActor
final class RokidSessionTests: XCTestCase {
    let view = RokidView(title: "Avenkin", body: "Kia ora")

    func testAuthRequiresExplicitRequestAndLiveLink() throws {
        let sdk = TestRokidClient()
        let session = RokidSession(client: sdk)
        let callback = try XCTUnwrap(URL(string: "\(RokidSession.callbackScheme)://auth/callback?success=true"))
        XCTAssertTrue(session.consume(callback))
        XCTAssertEqual(sdk.callbacks, 0)
        XCTAssertFalse(session.consume(try XCTUnwrap(URL(string: "openglasses://settings"))))
        // The SDK's default scheme is shared by every app built from Rokid's sample.
        XCTAssertFalse(session.consume(try XCTUnwrap(URL(string: "cxrl://auth/callback?success=true"))))
        XCTAssertTrue(RokidSession.callbackScheme.hasSuffix(".rokid"))
        session.connect(camera: false)
        session.connect(camera: true)
        XCTAssertEqual(sdk.requests, [false])
        XCTAssertTrue(session.consume(try XCTUnwrap(URL(string: "\(RokidSession.callbackScheme)://other/callback"))))
        XCTAssertEqual(sdk.callbacks, 0)
        XCTAssertTrue(session.consume(callback))
        XCTAssertTrue(session.consume(callback))
        XCTAssertEqual(sdk.callbacks, 1)
        sdk.approval?(true)
        XCTAssertEqual(session.status, .connecting)
        sdk.connected = true
        sdk.onChange?()
        XCTAssertTrue(session.isConnected)
        session.disconnect()
        sdk.approval?(true)
        XCTAssertEqual(session.status, .idle)
    }

    func testExpiryAndUnreachableGlassesEndTheAttempt() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession(timeout: .milliseconds(20))
        sdk.authorized = false
        sdk.onChange?()
        XCTAssertEqual(session.status, .failed(.authorization))
        sdk.authorized = true
        session.connect(camera: true)
        sdk.approval?(true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(session.status, .failed(.timeout))
        sdk.connected = true
        sdk.onChange?()
        XCTAssertFalse(session.isConnected)
    }

    func testRejectionAndMissingSDK() {
        let sdk = TestRokidClient()
        let session = RokidSession(client: sdk)
        session.connect(camera: true)
        sdk.approval?(false)
        XCTAssertEqual(session.status, .failed(.authorization))
        let missing = RokidSession(client: nil)
        missing.connect(camera: true)
        XCTAssertEqual(missing.status, .unavailable)
        XCTAssertFalse(missing.isConnected)
    }

    func testOpenThenOnlyChangedNodesAndClose() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession()
        let changed = RokidView(title: view.title, body: "Tāne \"树\"\n🐦")
        try await session.display(view)
        try await session.display(view)
        try await session.display(changed)
        try await session.clear()
        XCTAssertEqual(sdk.operations.count, 3)
        guard case .open(let json) = sdk.operations[0], case .update(let delta) = sdk.operations[1] else {
            return XCTFail("Expected open then update")
        }
        let layout = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        XCTAssertEqual(layout?["type"] as? String, "LinearLayout")
        XCTAssertEqual((layout?["props"] as? [String: String])?["id"], "root")
        let edits = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(delta.utf8)) as? [[String: Any]])
        XCTAssertEqual(edits.count, 1)
        XCTAssertEqual(edits.first?["id"] as? String, "body")
        XCTAssertEqual((edits.first?["props"] as? [String: String])?["text"], changed.body)
        XCTAssertEqual(sdk.operations.last, .close)
    }

    func testPhotoWaitsForStartedAndClosesOnlyTemporaryHUD() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession()
        sdk.hold = true
        let photo = Task { try await session.capture() }
        for _ in 0..<100 where sdk.reply == nil { await Task.yield() }
        XCTAssertNotNil(sdk.reply)
        sdk.reply?(.success(Data()))
        await Task.yield()
        XCTAssertEqual(sdk.operations.count, 1)
        sdk.hold = false
        sdk.running = true
        sdk.onChange?()
        let bytes = try await photo.value
        XCTAssertEqual(bytes, sdk.photo)
        XCTAssertEqual(sdk.operations.suffix(2), [.photo, .close])
        try await session.display(view)
        _ = try await session.capture()
        XCTAssertEqual(sdk.operations.last, .photo)
        XCTAssertTrue(sdk.running)
    }

    func testCancellingAStillReleasesItsTemporaryView() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession()
        sdk.holdPhoto = true
        let photo = Task { try await session.capture() }
        for _ in 0..<100 where sdk.reply == nil { await Task.yield() }
        let lateReply = try XCTUnwrap(sdk.reply)
        photo.cancel()
        do { _ = try await photo.value; XCTFail("Cancelled") }
        catch is CancellationError {}
        XCTAssertFalse(sdk.running)
        XCTAssertEqual(sdk.operations.last, .close)
        lateReply(.success(sdk.photo))
        try await session.display(view)
        XCTAssertTrue(sdk.running)
    }

    func testDisconnectAndLateCompletionCannotReviveSession() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession()
        sdk.hold = true
        let pending = Task { try await session.display(view) }
        for _ in 0..<100 where sdk.reply == nil { await Task.yield() }
        XCTAssertNotNil(sdk.reply)
        session.disconnect()
        sdk.reply?(.success(Data()))
        do { try await pending.value; XCTFail("Disconnected") }
        catch { XCTAssertEqual(error as? RokidError, .disconnected) }
        XCTAssertFalse(session.isConnected)
    }

    func testPauseAndTimeoutAreBounded() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession(timeout: .milliseconds(20))
        sdk.paused = true
        sdk.onChange?()
        do { try await session.display(view); XCTFail("Paused") }
        catch { XCTAssertEqual(error as? RokidError, .paused) }
        XCTAssertTrue(sdk.operations.isEmpty)
        sdk.paused = false
        sdk.onChange?()
        sdk.hold = true
        do { try await session.display(view); XCTFail("Missing callback") }
        catch { XCTAssertEqual(error as? RokidError, .timeout) }
        sdk.hold = false
        try await session.display(view)
    }

    /// The SDK reconnects by itself. Giving up would clear the approval in Hi Rokid.
    func testADroppedLinkWaitsAndTheHUDIsAskedToDrawAgain() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession(timeout: .milliseconds(20))
        try await session.display(view)
        var ready = 0
        let token = session.ready.sink { ready += 1 }
        sdk.connected = false
        sdk.running = false
        sdk.onChange?()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(session.status, .connecting)
        XCTAssertEqual(ready, 0)
        sdk.connected = true
        sdk.onChange?()
        XCTAssertTrue(session.isConnected)
        XCTAssertEqual(ready, 1)
        XCTAssertEqual(sdk.requests.count, 1)
        token.cancel()
    }

    func testAPhotoWaitsForThePictureStillOwed() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession()
        sdk.holdPhoto = true
        let first = Task { try await session.capture() }
        for _ in 0..<100 where sdk.reply == nil { await Task.yield() }
        let lateReply = try XCTUnwrap(sdk.reply)
        first.cancel()
        _ = try? await first.value
        sdk.holdPhoto = false
        do { _ = try await session.capture(); XCTFail("The first picture is still owed") }
        catch { XCTAssertEqual(error as? RokidError, .busy) }
        XCTAssertEqual(sdk.operations.filter { $0 == .photo }.count, 1)
        lateReply(.success(sdk.photo))
        _ = try await session.capture()
        XCTAssertEqual(sdk.operations.filter { $0 == .photo }.count, 2)
    }

    func testAPictureThatNeverComesStopsBlockingPhotos() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession(timeout: .milliseconds(20))
        sdk.holdPhoto = true
        do { _ = try await session.capture(); XCTFail("No answer") }
        catch { XCTAssertEqual(error as? RokidError, .timeout) }
        sdk.holdPhoto = false
        try await Task.sleep(for: .milliseconds(100))
        _ = try await session.capture()
    }

    func testAFrameRefusedDuringAPhotoIsAskedForAgain() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession()
        try await session.display(view)
        var ready = 0
        let token = session.ready.sink { ready += 1 }
        sdk.holdPhoto = true
        let photo = Task { try await session.capture() }
        for _ in 0..<100 where sdk.reply == nil { await Task.yield() }
        do { try await session.display(RokidView(title: "Avenkin", body: "Next")); XCTFail("Busy") }
        catch { XCTAssertEqual(error as? RokidError, .busy) }
        XCTAssertEqual(ready, 0)
        sdk.reply?(.success(sdk.photo))
        _ = try await photo.value
        XCTAssertEqual(ready, 1)
        token.cancel()
    }

    /// The SDK keeps one photo callback and no request id. A photo that fails after it was asked
    /// for may still arrive, and must not be handed to the next request.
    func testAPhotoThatFailsLateStillHoldsTheNext() async throws {
        let sdk = TestRokidClient()
        sdk.running = true
        let session = sdk.makeSession(timeout: .milliseconds(200))
        sdk.holdPhoto = true
        let first = Task { try await session.capture() }
        while sdk.reply == nil { await Task.yield() }
        sdk.reply?(.failure(.rejected))
        do { _ = try await first.value; XCTFail("Expected the failure") } catch {
            XCTAssertEqual(error as? RokidError, .rejected)
        }
        sdk.holdPhoto = false
        do { _ = try await session.capture(); XCTFail("Expected busy") } catch {
            XCTAssertEqual(error as? RokidError, .busy)
        }
        try await Task.sleep(for: .milliseconds(400))
        let photo = try await session.capture()
        XCTAssertEqual(photo, sdk.photo)
    }

    /// A session that resumes still has its view, so it is updated, never opened a second time.
    func testAResumedViewIsUpdatedInFull() async throws {
        let sdk = TestRokidClient()
        let session = sdk.makeSession()
        try await session.display(view)
        sdk.paused = true
        sdk.onChange?()
        sdk.paused = false
        sdk.onChange?()
        try await session.display(view)
        XCTAssertEqual(sdk.operations.count, 2)
        guard case .open = sdk.operations[0], case .update(let json) = sdk.operations[1] else {
            return XCTFail("Expected open then update")
        }
        let edits = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        XCTAssertEqual(Set(edits.compactMap { $0["id"] as? String }), ["title", "body"])
    }

    /// The glasses send WebP; the rest of the app is handed a JPEG.
    func testAWebPPhotoBecomesAJPEG() async throws {
        let webP = try XCTUnwrap(Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA"))
        let sdk = TestRokidClient()
        sdk.photo = webP
        let session = sdk.makeSession()
        let data = try await session.capture()
        XCTAssertTrue(data.starts(with: [0xff, 0xd8]))
        XCTAssertNil(RokidPhoto.jpeg(from: Data("RIFF0000WEBPnot a picture".utf8)))
        XCTAssertNil(RokidPhoto.jpeg(from: Data([0x89, 0x50, 0x4e, 0x47])))
    }

    func testDeniedOrInvalidPhotoNeverBecomesGlassesEvidence() async {
        let sdk = TestRokidClient()
        let session = sdk.makeSession(camera: false)
        do { _ = try await session.capture(); XCTFail("Permission required") }
        catch { XCTAssertEqual(error as? RokidError, .cameraDenied) }
        XCTAssertTrue(sdk.operations.isEmpty)
        sdk.cameraAllowed = true
        sdk.photo = Data()
        do { _ = try await session.capture(); XCTFail("Empty data") }
        catch { XCTAssertEqual(error as? RokidError, .rejected) }
        XCTAssertEqual(sdk.operations.last, .close)
    }
}
