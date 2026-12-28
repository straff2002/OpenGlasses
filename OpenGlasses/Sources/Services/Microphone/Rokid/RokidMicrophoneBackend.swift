import Foundation

/// Voice stays on the iOS Bluetooth headset route. CXR-L recording would require
/// a separate microphone grant and a running Custom View.
@MainActor
protocol RokidAudioTransporting: AnyObject {
    var isConnected: Bool { get }
    func connect() async throws
    func disconnect()
    /// Encoded frames in `MicrophoneCapabilities.encoding`.
    var onAudioFrame: ((Data) -> Void)? { get set }
    var onDisconnect: ((Error?) -> Void)? { get set }
}

/// The app does not request the native microphone scope.
@MainActor
final class RokidAudioTransport: RokidAudioTransporting {
    private(set) var isConnected = false
    var onAudioFrame: ((Data) -> Void)?
    var onDisconnect: ((Error?) -> Void)?

    func connect() async throws {
        throw RokidMicrophoneError.notConnected
    }

    func disconnect() {}
}

@MainActor
final class RokidMicrophoneBackend: GlassesMicrophoneBackend {
    let capabilities: MicrophoneCapabilities = .bluetoothHeadsetOnly

    private let transport: RokidAudioTransporting

    var isAvailable: Bool { transport.isConnected }
    var onAudioFrame: ((Data) -> Void)?
    var onError: ((Error) -> Void)?

    init(transport: RokidAudioTransporting? = nil) {
        // Resolved here rather than as a default argument: a default-argument thunk is
        // nonisolated and so cannot construct the @MainActor transport. Same reason
        // `CameraService.init` resolves `backend ?? MetaCameraBackend()` inside its body.
        let transport = transport ?? RokidAudioTransport()
        self.transport = transport
        self.transport.onAudioFrame = { [weak self] data in
            self?.onAudioFrame?(data)
        }
        self.transport.onDisconnect = { [weak self] error in
            guard let self else { return }
            self.onError?(error ?? RokidMicrophoneError.notConnected)
        }
    }

    func startCapture() async throws {
        guard capabilities.streamsWearerAudio else {
            throw RokidMicrophoneError.streamUnavailable
        }
        guard isAvailable else {
            throw RokidMicrophoneError.notPaired
        }
        guard !transport.isConnected else { return }
        do {
            try await transport.connect()
        } catch {
            onError?(error)
            throw error
        }
        guard transport.isConnected else {
            throw RokidMicrophoneError.notConnected
        }
    }

    func stopCapture() async {
        transport.disconnect()
    }

    func shutdown() async {
        await stopCapture()
    }

    func resetAfterError() {}
}

enum RokidMicrophoneError: Error, Equatable, LocalizedError {
    /// No Rokid device has been paired in Settings.
    case notPaired
    /// The transport is not connected.
    case notConnected
    /// The glasses-native stream is not implemented for this backend.
    case streamUnavailable

    var errorDescription: String? {
        switch self {
        case .notPaired:
            return String(localized: "No Rokid Glasses are paired.")
        case .notConnected:
            return String(localized: "Not connected to Rokid Glasses.")
        case .streamUnavailable:
            return String(localized: "Rokid's microphone stream can't be used from this app — the Bluetooth headset route still works.")
        }
    }
}
