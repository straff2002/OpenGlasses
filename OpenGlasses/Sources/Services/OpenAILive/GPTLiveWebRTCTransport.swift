import Foundation
import UIKit
import WebRTC

/// GPT-Live over WebRTC (Plan OQ): an audio section, an optional send-only video section with
/// H.264 first, and the `oai-events` data channel.
///
/// WebRTC's audio stays off until `startAudio()`, which a connection check never calls: see
/// `GPTLiveWebRTCAudio`. Nothing here logs SDP or a message's content.
@MainActor
final class GPTLiveWebRTCTransport: GPTLiveMediaTransport {
    var onChannelOpen: (() -> Void)?
    var onMessage: (([String: Any]) -> Void)?
    var onDisconnected: (() -> Void)?

    private var factory: RTCPeerConnectionFactory?
    private var peerConnection: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var observer: GPTLivePeerObserver?
    private var videoTransceiver: RTCRtpTransceiver?
    private var videoTrack: RTCVideoTrack?
    private var capturer: GlassesVideoCapturer?
    private var gathering: CheckedContinuation<Void, Error>?
    private var isClosed = false
    private let capturesMicrophone: Bool
    private var audioTransceiver: RTCRtpTransceiver?
    private var microphoneTrack: RTCAudioTrack?
    private var isMicrophoneEnabled = true
    private var isAudioRunning = false
    private let audio = GPTLiveWebRTCAudio()

    /// Without the microphone the audio section is offered both ways with nothing captured to send.
    init(capturesMicrophone: Bool) {
        self.capturesMicrophone = capturesMicrophone
        audio.onEvicted = { [weak self] in
            // Reported as a lost connection, or a session still running would go deaf in silence.
            let report = self?.onDisconnected
            self?.close()
            report?()
        }
    }

    func makeOffer(includeVideo: Bool) async throws -> String {
        guard !isClosed, peerConnection == nil else { throw GPTLiveTransportError.closed }
        audio.hold()

        let encoders = RTCDefaultVideoEncoderFactory()
        // This WebRTC build has no codec preference on a transceiver; the encoder factory's
        // preferred codec is what orders the offer.
        if let h264 = RTCDefaultVideoEncoderFactory.supportedCodecs().first(where: { $0.name == kRTCVideoCodecH264Name }) {
            encoders.preferredCodec = h264
        }
        let factory = RTCPeerConnectionFactory(encoderFactory: encoders,
                                               decoderFactory: RTCDefaultVideoDecoderFactory())
        self.factory = factory

        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let observer = GPTLivePeerObserver()
        self.observer = observer
        observe(observer)
        guard let connection = factory.peerConnection(with: configuration, constraints: constraints,
                                                      delegate: observer) else {
            throw GPTLiveTransportError.cannotCreateConnection
        }
        peerConnection = connection

        guard addAudio(to: connection, factory: factory) else { throw GPTLiveTransportError.cannotCreateConnection }
        if includeVideo {
            let video = RTCRtpTransceiverInit()
            video.direction = .sendOnly
            videoTransceiver = connection.addTransceiver(of: .video, init: video)
        }
        // Before the offer, or the offer has no section for it.
        guard let channel = connection.dataChannel(forLabel: "oai-events",
                                                   configuration: RTCDataChannelConfiguration()) else {
            throw GPTLiveTransportError.cannotCreateConnection
        }
        channel.delegate = observer
        self.channel = channel

        let offer = try await connection.offer(for: constraints)
        guard !isClosed else { throw GPTLiveTransportError.closed }
        try await connection.setLocalDescription(offer)
        try await waitForGathering(connection)
        guard let sdp = connection.localDescription?.sdp else { throw GPTLiveTransportError.cannotCreateConnection }
        return sdp
    }

    func applyAnswer(_ sdp: String) async throws {
        guard !isClosed, let peerConnection else { throw GPTLiveTransportError.closed }
        try await peerConnection.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp))
    }

    func send(_ json: [String: Any]) {
        guard let channel, channel.readyState == .open,
              let data = try? JSONSerialization.data(withJSONObject: json) else {
            PrivacyLog.realtimeSendSkipped(.openai, kind: .text, reason: .notReady)
            return
        }
        if !channel.sendData(RTCDataBuffer(data: data, isBinary: false)) {
            PrivacyLog.realtimeSession(.openai, .unhandledEvent, detail: PrivacyToken("gptLiveSendRefused"))
        }
    }

    func startAudio() {
        guard !isClosed else { return }
        isAudioRunning = true
        audio.start()
        microphoneTrack?.isEnabled = isMicrophoneEnabled
    }

    func stopAudio() {
        isAudioRunning = false
        microphoneTrack?.isEnabled = false
        audio.stop()
    }

    func setMicrophoneEnabled(_ enabled: Bool) {
        isMicrophoneEnabled = enabled
        microphoneTrack?.isEnabled = enabled && isAudioRunning
    }

    func setOutputSilenced(_ silenced: Bool) {
        audioTransceiver?.receiver.track?.isEnabled = !silenced
    }

    func attachCamera() {
        guard !isClosed, let factory, let videoTransceiver else { return }
        if videoTrack == nil {
            let source = factory.videoSource()
            capturer = GlassesVideoCapturer(delegate: source)
            videoTrack = factory.videoTrack(with: source, trackId: "gpt_live_video")
        }
        videoTransceiver.sender.track = videoTrack
    }

    func detachCamera() {
        videoTransceiver?.sender.track = nil
    }

    func pushVideoFrame(_ image: UIImage) {
        guard videoTransceiver?.sender.track != nil else { return }
        capturer?.push(image)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        finishGathering(.failure(GPTLiveTransportError.closed))
        stopAudio()
        observer?.stop()
        channel?.delegate = nil
        channel?.close()
        peerConnection?.close()
        channel = nil
        capturer = nil
        videoTrack = nil
        videoTransceiver = nil
        audioTransceiver = nil
        microphoneTrack = nil
        peerConnection = nil
        observer = nil
        factory = nil
        audio.release()
    }

    // MARK: - ICE gathering

    private func waitForGathering(_ connection: RTCPeerConnection) async throws {
        guard !isClosed else { throw GPTLiveTransportError.closed }
        guard connection.iceGatheringState != .complete else { return }
        // The observer's callbacks hop to this actor, so a completion can't slip in between.
        try await withCheckedThrowingContinuation { gathering = $0 }
    }

    private func finishGathering(_ result: Result<Void, Error>) {
        gathering?.resume(with: result)
        gathering = nil
    }

    private func observe(_ observer: GPTLivePeerObserver) {
        observer.onGatheringComplete = { [weak self] in self?.finishGathering(.success(())) }
        observer.onChannelOpen = { [weak self] in self?.onChannelOpen?() }
        observer.onMessage = { [weak self] data in
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            self?.onMessage?(json)
        }
        observer.onDisconnected = { [weak self] in
            // A failure while gathering has to end the wait too.
            self?.finishGathering(.failure(GPTLiveTransportError.closed))
            self?.onDisconnected?()
        }
    }

    // MARK: - Microphone

    private func addAudio(to connection: RTCPeerConnection, factory: RTCPeerConnectionFactory) -> Bool {
        let settings = RTCRtpTransceiverInit()
        settings.direction = .sendRecv
        guard capturesMicrophone else {
            audioTransceiver = connection.addTransceiver(of: .audio, init: settings)
            return audioTransceiver != nil
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let source = factory.audioSource(with: constraints)
        let track = factory.audioTrack(with: source, trackId: "gpt_live_audio")
        track.isEnabled = false
        microphoneTrack = track
        audioTransceiver = connection.addTransceiver(with: track, init: settings)
        return audioTransceiver != nil
    }
}

/// WebRTC's delegates, called on its own threads. Each call is passed to the main queue, which
/// keeps the data channel's messages in order.
private final class GPTLivePeerObserver: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    // Set before the connection exists and read only on the main queue.
    @MainActor var onGatheringComplete: (() -> Void)?
    @MainActor var onChannelOpen: (() -> Void)?
    @MainActor var onMessage: ((Data) -> Void)?
    @MainActor var onDisconnected: (() -> Void)?

    @MainActor override init() { super.init() }

    @MainActor func stop() {
        onGatheringComplete = nil
        onChannelOpen = nil
        onMessage = nil
        onDisconnected = nil
    }

    private func onMain(_ work: @escaping @MainActor (GPTLivePeerObserver) -> Void) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                work(self)
            }
        }
    }

    // MARK: Peer connection

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        if newState == .complete { onMain { $0.onGatheringComplete?() } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        // `disconnected` often recovers by itself; `failed` does not.
        if newState == .failed { onMain { $0.onDisconnected?() } }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    // MARK: Data channel

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        switch dataChannel.readyState {
        case .open: onMain { $0.onChannelOpen?() }
        case .closed: onMain { $0.onDisconnected?() }
        default: break
        }
    }
    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let data = buffer.data
        onMain { $0.onMessage?(data) }
    }
}
