#if AVENKIN_ROKID && !AVENKIN_PHONE_ONLY && !targetEnvironment(simulator)
import Foundation
import Combine
import RGCxrClient

/// The only vendor-facing type, written against RGCxrClient 1.1.1. Initialise lazily on Connect,
/// never enable RGLog, and discard tokens, device identifiers and vendor error descriptions at
/// this boundary.
///
/// In 1.1 a session **is** a Custom View: it is made with its layout, connected with the token,
/// and closed to take the view down. A closed session is never reused. The Bluetooth link is the
/// SDK's own: it comes up after approval and reconnects by itself.
@MainActor
final class RokidSDKClient: RokidClient {
    private var link: (any RGCxrLink)?
    private var session: (any RGCxrCustomViewSession)?
    private var subscriptions = Set<AnyCancellable>()
    private var sessionSubscriptions = Set<AnyCancellable>()
    private var linked = false
    private var generation = UUID()
    /// The photo request the glasses have not answered. Their error arrives on a publisher, not
    /// on the request's own callback.
    private var photoReply: ((Result<Data, RokidError>) -> Void)?
    var onChange: (() -> Void)?

    private var expiry: Task<Void, Never>?
    var authorized: Bool { link != nil && CxrClient.shared.auth.isAuthenticated() }
    var connected: Bool { linked && authorized }
    var cameraAllowed: Bool { link != nil && CxrClient.shared.auth.hasPermission(.camera) }
    var running: Bool { session?.state == .started }
    var paused: Bool { session?.state == .paused }

    func authorize(camera: Bool, completion: @escaping (Bool) -> Void) {
        let name = "Avenkin"
        CxrClient.initialize(mode: .customView, options: .init(appDisplayName: name, pageName: nil))
        guard CxrClient.initializationMode == .customView else { completion(false); return }
        CxrClient.shared.auth.config.callbackScheme = RokidSession.callbackScheme
        let link = CxrClient.makeLink(appDisplayName: name)
        self.link = link
        let id = generation
        link.events.connectionStatePublisher.receive(on: DispatchQueue.main).sink { [weak self] up in
            guard let self, self.generation == id else { return }
            self.linked = up
            self.onChange?()
        }.store(in: &subscriptions)
        link.events.authStatePublisher.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.generation == id else { return }
            self.expiry?.cancel()
            if let end = CxrClient.shared.auth.expiresAt, end.isFinite {
                self.expiry = Task { [weak self] in
                    while end > Date().timeIntervalSince1970 {
                        let seconds = min(3600, max(0.1, end - Date().timeIntervalSince1970))
                        do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    }
                    guard let self, self.generation == id else { return }
                    self.onChange?()
                }
            }
            self.onChange?()
        }.store(in: &subscriptions)
        // Hi Rokid refuses an empty list ("missing_scopes" in Rokid's sample), and the display has
        // no scope of its own, so a display-only connection asks for the least sensitive one.
        link.authenticate(scopes: camera ? [.camera] : [.media]) { result in
            let allowed: Bool
            switch result {
            case .success: allowed = true
            case .failure: allowed = false
            }
            Task { @MainActor in completion(allowed) }
        }
    }

    func handle(_ url: URL) -> Bool { link?.handleOpenURL(url) == true }

    func disconnect() {
        guard let link else { return }
        generation = UUID()
        expiry?.cancel()
        expiry = nil
        subscriptions.removeAll()
        dropSession(closing: true)
        link.disconnect()
        // Disconnect clears the BLE target. A cached token alone cannot reconnect it.
        CxrClient.shared.auth.clearAuthentication()
        self.link = nil
        linked = false
    }

    private func dropSession(closing: Bool) {
        sessionSubscriptions.removeAll()
        if closing, let session, session.state != .idle { session.close(callback: nil) }
        session = nil
        photoReply = nil
    }

    func perform(_ operation: RokidOperation, completion: @escaping (Result<Data, RokidError>) -> Void) {
        guard connected, !paused else { completion(.failure(.disconnected)); return }
        let ack: (Bool) -> Void = { ok in
            Task { @MainActor in completion(ok ? .success(Data()) : .failure(.rejected)) }
        }
        let error: RGCxrClientError?
        switch operation {
        case .open(let layout):
            open(layout, completion: completion)
            return
        case .update(let edits):
            guard let session, running else { completion(.failure(.disconnected)); return }
            error = session.customView.update(edits, callback: ack)
        case .close:
            guard let session, session.state != .idle else { completion(.success(Data())); return }
            error = session.close { ok, _ in ack(ok) }
        case .photo:
            guard let session, cameraAllowed, running else { completion(.failure(.cameraDenied)); return }
            photoReply = completion
            error = session.media.takePhoto(width: 1920, height: 1080, quality: 80) { [weak self] data in
                Task { @MainActor in self?.answerPhoto(.success(data)) }
            }
            if error != nil { photoReply = nil }
        }
        if error != nil { completion(.failure(.rejected)) }
    }

    private func answerPhoto(_ result: Result<Data, RokidError>) {
        let reply = photoReply
        photoReply = nil
        reply?(result)
    }

    /// A view is opened by making a session with its layout and connecting it. The glasses allow
    /// one session at a time, so one that is still closing is waited for, and any other leftover
    /// is closed and the request refused; the HUD asks again with its next frame.
    private func open(_ layout: String, completion: @escaping (Result<Data, RokidError>) -> Void) {
        guard let link else { completion(.failure(.disconnected)); return }
        if let old = session, old.state == .terminating {
            let id = generation
            var waiting = true
            let proceed = { [weak self] in
                guard waiting, old.state == .idle, let self, self.generation == id, self.session === old else { return }
                waiting = false
                self.session = nil
                self.open(layout, completion: completion)
            }
            sessionSubscriptions.removeAll()
            old.statePublisher.receive(on: DispatchQueue.main).sink { _ in proceed() }.store(in: &sessionSubscriptions)
            proceed() // It may have finished before the subscription.
            return
        }
        if let old = session, old.state != .idle {
            dropSession(closing: true)
            completion(.failure(.busy))
            return
        }
        dropSession(closing: false)
        let session = link.makeCustomViewSession(viewData: layout, aiInterceptMode: .allowWithPause)
        self.session = session
        let id = generation
        session.statePublisher.receive(on: DispatchQueue.main).sink { [weak self, weak session] event in
            guard let self, self.generation == id, let session, self.session === session else { return }
            switch event.reason {
            case .chainTorn, .linkChainTorn:
                // Rokid: the token no longer works after these. Only a new approval does.
                CxrClient.shared.auth.clearAuthentication()
            default:
                break
            }
            self.onChange?()
        }.store(in: &sessionSubscriptions)
        session.mediaEvents.imagePublisher.receive(on: DispatchQueue.main).sink { [weak self, weak session] event in
            guard let self, let session, self.session === session else { return }
            if case .error = event { self.answerPhoto(.failure(.rejected)) }
        }.store(in: &sessionSubscriptions)
        let error = session.connect(token: CxrClient.shared.auth.getCurrentToken()) { [weak self] ok, error in
            Task { @MainActor in
                completion(ok ? .success(Data()) : .failure(.rejected))
                if !ok, error == .notAuthenticated { self?.approvalEnded(id) }
            }
        }
        if error != nil { completion(.failure(.rejected)) }
        if error == .notAuthenticated { approvalEnded(id) }
    }

    /// The SDK refused the token. Only a new approval in Hi Rokid replaces it.
    private func approvalEnded(_ id: UUID) {
        guard generation == id else { return }
        CxrClient.shared.auth.clearAuthentication()
        onChange?()
    }
}
#endif
