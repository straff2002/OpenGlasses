import Combine
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The glasses answer a photo request with WebP (Rokid's docs, checked on their hardware); the
/// app's stills are JPEG everywhere else. Anything that is neither is refused.
enum RokidPhoto {
    static func jpeg(from data: Data) -> Data? {
        if data.starts(with: [0xff, 0xd8]), data.suffix(2) == Data([0xff, 0xd9]) { return data }
        guard data.count > 12, data.prefix(4) == Data("RIFF".utf8),
              data.subdata(in: data.startIndex + 8..<data.startIndex + 12) == Data("WEBP".utf8),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        // Copies the picture's own properties, orientation included.
        let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
        CGImageDestinationAddImageFromSource(destination, source, 0, options)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

enum RokidError: LocalizedError, Equatable {
    case unavailable, authorization, disconnected, paused, busy, rejected, timeout, cameraDenied

    var errorDescription: String? {
        switch self {
        case .unavailable: return String(localized: "These glasses can't be connected in this version of the app.")
        case .authorization: return String(localized: "Hi Rokid's approval was refused or has ended. Connect through Hi Rokid again.")
        case .disconnected: return String(localized: "Connect your glasses through Hi Rokid.")
        case .paused: return String(localized: "Hi Rokid is using the glasses. Try again when it's done.")
        case .busy: return String(localized: "The glasses are busy. Try again.")
        case .rejected: return String(localized: "The glasses couldn't do that. Try again.")
        case .timeout: return String(localized: "The glasses didn't answer in time.")
        case .cameraDenied: return String(localized: "Allow camera access in Hi Rokid to take photos.")
        }
    }
}

enum RokidOperation: Equatable {
    case open(String), update(String), close, photo
}

@MainActor
protocol RokidClient: AnyObject {
    var authorized: Bool { get }
    var connected: Bool { get }
    var cameraAllowed: Bool { get }
    var running: Bool { get }
    var paused: Bool { get }
    var onChange: (() -> Void)? { get set }
    func authorize(camera: Bool, completion: @escaping (Bool) -> Void)
    func handle(_ url: URL) -> Bool
    func disconnect()
    func perform(_ operation: RokidOperation, completion: @escaping (Result<Data, RokidError>) -> Void)
}

/// CXR-L has one link and one Custom View per process. Camera and HUD share both. Opening a view
/// starts a session on the glasses and closing it ends that session (`RokidSDKClient`).
/// Only an explicit user action can start authorisation or request another scope.
@MainActor
final class RokidSession: ObservableObject {
    static let shared = RokidSession(client: makeClient())
    /// Hi Rokid returns the approval by opening this scheme. Rokid asks for one no other app
    /// uses; the SDK's default, `cxrl`, is the one every app built from its sample registers.
    /// `Info.plist` registers the same value, as `$(PRODUCT_BUNDLE_IDENTIFIER:lower).rokid`.
    nonisolated static let callbackScheme = (Bundle.main.bundleIdentifier ?? "com.openglasses.app").lowercased() + ".rokid"
    #if AVENKIN_ROKID && !AVENKIN_PHONE_ONLY && !targetEnvironment(simulator)
    nonisolated static let included = true
    private static func makeClient() -> RokidClient? { RokidSDKClient() }
    #else
    nonisolated static let included = false
    private static func makeClient() -> RokidClient? { nil }
    #endif

    enum Status: Equatable {
        case unavailable, idle, authorizing, connecting, connected, paused, failed(RokidError)
        var label: String {
            switch self {
            case .unavailable: return String(localized: "Can't connect")
            case .idle: return String(localized: "Not connected")
            case .authorizing: return String(localized: "Waiting for Hi Rokid…")
            case .connecting: return String(localized: "Connecting…")
            case .connected: return String(localized: "Connected")
            case .paused: return String(localized: "Paused")
            case .failed(let error): return error.localizedDescription
            }
        }
    }

    @Published private(set) var status: Status
    var isConnected: Bool { status == .connected && client?.connected == true && client?.paused == false }
    var cameraAllowed: Bool { client?.cameraAllowed == true }
    let invalidated = PassthroughSubject<Void, Never>()
    /// The display can take a frame again: the link came up or resumed, or a photo that kept a
    /// frame off the lens has finished. What was refused is not queued, so the HUD draws again.
    let ready = PassthroughSubject<Void, Never>()
    private let client: RokidClient?
    private var lastView: RokidView?
    private var attempt = UUID()
    private var receivedCallback = false
    private var connectionDeadline: Task<Void, Never>?
    private var operationID: UUID?
    private var pending: CheckedContinuation<Data, Error>?
    private var deadline: Task<Void, Never>?
    private var opening = false
    private var closeWhenDone = false
    /// The photo the glasses have not answered yet. The SDK keeps one photo callback and no request
    /// id, so a new request would be handed the old picture. Outlives a cancel or a timeout.
    private var photoID: UUID?
    private var photoExpiry: Task<Void, Never>?
    /// A photo owns the one view from start to finish; a frame that arrives meanwhile is refused.
    private var capturing = false
    private var frameRefusedByPhoto = false
    private let timeout: Duration

    init(client: RokidClient?, timeout: Duration = .seconds(35)) {
        self.client = client
        self.timeout = timeout
        status = client == nil ? .unavailable : .idle
        client?.onChange = { [weak self] in self?.stateChanged() }
    }

    func connect(camera: Bool) {
        guard let client, status != .authorizing else { return }
        if isConnected && (!camera || cameraAllowed) { return }
        disconnect()
        status = .authorizing
        startConnectionDeadline(.seconds(75))
        let id = attempt
        client.authorize(camera: camera) { [weak self] success in
            guard let self, self.attempt == id, self.status == .authorizing else { return }
            guard success else {
                self.disconnect()
                self.status = .failed(.authorization)
                return
            }
            self.status = .connecting
            self.startConnectionDeadline(self.timeout)
            self.stateChanged()
        }
    }

    private func startConnectionDeadline(_ duration: Duration) {
        connectionDeadline?.cancel()
        let id = attempt
        connectionDeadline = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard let self, self.attempt == id,
                  self.status == .authorizing || self.status == .connecting else { return }
            self.disconnect()
            self.status = .failed(.timeout)
        }
    }

    /// Consume the entire dedicated scheme before Meta routing or callback diagnostics.
    func consume(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == Self.callbackScheme else { return false }
        if status == .authorizing, !receivedCallback, url.host == "auth", url.path == "/callback",
           url.user == nil, url.password == nil, url.port == nil {
            receivedCallback = client?.handle(url) == true
        }
        return true
    }

    func disconnect() {
        attempt = UUID()
        receivedCallback = false
        connectionDeadline?.cancel()
        connectionDeadline = nil
        status = client == nil ? .unavailable : .idle
        reset()
        forgetPhoto()
        client?.disconnect()
    }

    private func stateChanged() {
        guard let client, [.connecting, .paused, .connected].contains(status) else { return }
        guard client.authorized else {
            disconnect()
            status = .failed(.authorization)
            return
        }
        let previous = status
        status = !client.connected ? .connecting : client.paused ? .paused : .connected
        if status != .connecting {
            connectionDeadline?.cancel()
            connectionDeadline = nil
        }
        // A link that drops later has no deadline: the SDK reconnects by itself, and giving up
        // would clear the approval and send the wearer back to Hi Rokid. Cancel still ends it.
        if previous == .connected && status != .connected {
            reset()
        } else if !client.running && lastView != nil {
            lastView = nil
            invalidated.send()
        }
        if opening && client.running && isConnected, let id = operationID {
            finish(id, .success(Data()))
        }
        if previous != .connected && isConnected { ready.send() }
    }

    private func forgetPhoto() {
        photoExpiry?.cancel()
        photoExpiry = nil
        photoID = nil
    }

    private func reset() {
        lastView = nil
        closeWhenDone = false
        if let id = operationID { finish(id, .failure(.disconnected)) }
        invalidated.send()
    }

    func display(_ view: RokidView) async throws {
        guard !capturing else {
            frameRefusedByPhoto = true
            throw RokidError.busy
        }
        try await present(view)
    }

    private func present(_ view: RokidView) async throws {
        guard isConnected else { throw status == .paused ? RokidError.paused : .disconnected }
        guard !closeWhenDone else { throw RokidError.busy }
        if client?.running == true {
            // A view that is up is ours and has our layout. After a pause what it shows is not
            // known (`lastView` is nil), so every node is sent again.
            guard let edits = try view.changes(from: lastView) else { return }
            try await request(.update(edits))
        } else {
            try await request(.open(try view.layout()))
        }
        guard isConnected, client?.running == true else { throw RokidError.disconnected }
        lastView = view
    }

    func clear() async throws {
        lastView = nil
        if operationID != nil { closeWhenDone = true; return }
        guard isConnected, client?.running == true else { return }
        try await request(.close)
    }

    func capture() async throws -> Data {
        guard isConnected else { throw RokidError.disconnected }
        guard cameraAllowed else { throw RokidError.cameraDenied }
        let temporary = client?.running != true
        guard !capturing, operationID == nil, photoID == nil else { throw RokidError.busy }
        let generation = attempt
        capturing = true
        defer {
            capturing = false
            if frameRefusedByPhoto {
                frameRefusedByPhoto = false
                if isConnected { ready.send() }
            }
        }
        do {
            if temporary {
                try await present(RokidView(title: "Avenkin", body: String(localized: "Taking photo…")))
            }
            guard let data = RokidPhoto.jpeg(from: try await request(.photo)) else {
                throw RokidError.rejected
            }
            if temporary { try? await clear() }
            try Task.checkCancellation()
            guard attempt == generation else { throw RokidError.disconnected }
            return data
        } catch {
            if temporary && attempt == generation {
                // The caller may already be cancelled. Still release the temporary view.
                await Task { @MainActor in
                    guard self.attempt == generation else { return }
                    try? await self.clear()
                }.value
            }
            throw error
        }
    }

    // One request at a time. A late reply to an abandoned view request is ignored by its id. A
    // late photo cannot be told apart that way (see `photoID`), so the next photo waits for it,
    // or for `timeout` after it was abandoned.
    @discardableResult
    private func request(_ operation: RokidOperation) async throws -> Data {
        guard let client, isConnected else { throw RokidError.disconnected }
        guard operationID == nil else { throw RokidError.busy }
        try Task.checkCancellation()
        let id = UUID()
        let generation = attempt
        defer {
            if closeWhenDone && generation == attempt {
                Task { [weak self] in
                    guard let self, self.attempt == generation, self.closeWhenDone else { return }
                    self.closeWhenDone = false
                    try? await self.clear()
                }
            }
        }
        let data: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                operationID = id
                pending = continuation
                if operation == .photo { photoID = id }
                deadline = Task { [weak self, timeout] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    self?.finish(id, .failure(.timeout))
                }
                var asked = false
                client.perform(operation) { [weak self] result in
                    guard let self else { return }
                    // A photo is settled by its picture, or by a refusal before it was asked for.
                    // After a later failure the picture may still come, so it stays owed
                    // (`takePending` gives it `timeout`).
                    if self.photoID == id {
                        if case .failure = result, asked {} else { self.forgetPhoto() }
                    }
                    guard self.operationID == id else { return }
                    if case .open = operation, case .success = result, self.client?.running != true {
                        self.opening = true // The acknowledgement can precede glassReady.
                        return
                    }
                    self.finish(id, result)
                }
                asked = true
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id) }
        }
        try Task.checkCancellation()
        guard attempt == generation, isConnected else { throw RokidError.disconnected }
        return data
    }

    private func cancel(_ id: UUID) {
        guard operationID == id else { return }
        takePending(id)?.resume(throwing: CancellationError())
    }

    private func finish(_ id: UUID, _ result: Result<Data, RokidError>) {
        takePending(id)?.resume(with: result.mapError { $0 as Error })
    }

    private func takePending(_ id: UUID) -> CheckedContinuation<Data, Error>? {
        guard id == operationID else { return nil }
        deadline?.cancel()
        deadline = nil
        operationID = nil
        opening = false
        let continuation = pending
        pending = nil
        if id == photoID {
            // Abandoned without an answer: the picture may still arrive.
            photoExpiry = Task { [weak self, timeout] in
                do { try await Task.sleep(for: timeout) } catch { return }
                guard let self, self.photoID == id else { return }
                self.forgetPhoto()
            }
        }
        return continuation
    }
}
