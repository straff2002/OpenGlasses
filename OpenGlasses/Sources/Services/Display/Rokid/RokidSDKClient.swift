#if AVENKIN_ROKID && !AVENKIN_PHONE_ONLY && !targetEnvironment(simulator)
import Foundation
import Combine
import RGCxrClient

/// The only vendor-facing type. Initialise lazily on Connect, never enable RGLog, and
/// discard tokens, device identifiers and vendor error descriptions at this boundary.
@MainActor
final class RokidSDKClient: RokidClient {
    private var link: (any RGCxrLink)?
    private var session: (any RGCxrCustomViewSession)?
    private var subscriptions = Set<AnyCancellable>()
    private var linked = false
    private var generation = UUID()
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
        let session = link.makeCustomViewSession(aiInterceptMode: .allowWithPause)
        self.link = link
        self.session = session
        let id = generation
        link.events.connectionStatePublisher.receive(on: DispatchQueue.main).sink { [weak self] up in
            guard let self, self.generation == id else { return }
            self.linked = up
            self.onChange?()
        }.store(in: &subscriptions)
        session.statePublisher.receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self, self.generation == id else { return }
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
        if running { session?.customView.close(callback: nil) }
        link.disconnect()
        // Disconnect clears the BLE target. A cached token alone cannot reconnect it.
        CxrClient.shared.auth.clearAuthentication()
        self.session = nil
        self.link = nil
        linked = false
    }

    func perform(_ operation: RokidOperation, completion: @escaping (Result<Data, RokidError>) -> Void) {
        guard let session, connected, !paused else { completion(.failure(.disconnected)); return }
        let ack: (Bool) -> Void = { ok in
            Task { @MainActor in completion(ok ? .success(Data()) : .failure(.rejected)) }
        }
        let error: RGCxrClientError?
        switch operation {
        case .open(let json):
            error = session.customView.open(json) { ok, _ in ack(ok) }
        case .update(let json):
            error = session.customView.update(json, callback: ack)
        case .close:
            error = session.customView.close(callback: ack)
        case .photo:
            guard cameraAllowed, running else { completion(.failure(.cameraDenied)); return }
            error = session.media.takePhoto(width: 1920, height: 1080, quality: 80) { data in
                Task { @MainActor in completion(.success(data)) }
            }
        }
        if error != nil { completion(.failure(.rejected)) }
    }
}
#endif
