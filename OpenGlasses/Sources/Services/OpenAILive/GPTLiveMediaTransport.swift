import Foundation
import UIKit

/// The peer connection of a GPT-Live session, as a seam: `GPTLiveSessionService` is driven by a
/// fake in tests, and by `GPTLiveWebRTCTransport` in the app.
@MainActor
protocol GPTLiveMediaTransport: AnyObject {
    var onChannelOpen: (() -> Void)? { get set }
    /// One decoded JSON message, in the order it arrived.
    var onMessage: (([String: Any]) -> Void)? { get set }
    /// The connection is gone and will not come back by itself.
    var onDisconnected: (() -> Void)? { get set }

    /// The complete offer, once ICE gathering is done. The session machine holds the time limit;
    /// `close()` ends a wait that is still going.
    func makeOffer(includeVideo: Bool) async throws -> String
    func applyAnswer(_ sdp: String) async throws
    func send(_ json: [String: Any])
    /// Starts the microphone and the model's voice, on the audio session the app has already set up.
    /// Safe to repeat: a second call follows a change to that session.
    func startAudio()
    func stopAudio()
    /// The wearer's mute.
    func setMicrophoneEnabled(_ enabled: Bool)
    /// Mutes the model's voice on the phone, whatever OpenAI goes on sending.
    func setOutputSilenced(_ silenced: Bool)
    /// Puts the camera track on the video sender, with no new offer.
    func attachCamera()
    /// Takes it off again. The model keeps the frames it already has.
    func detachCamera()
    /// One frame from `GPTLiveVideoFeed`. Ignored while no camera is attached.
    func pushVideoFrame(_ image: UIImage)
    func close()
}

enum GPTLiveTransportError: Error {
    case cannotCreateConnection
    case closed
}
