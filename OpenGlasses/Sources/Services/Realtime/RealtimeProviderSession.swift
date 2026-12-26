import Foundation
import UIKit

/// Normalized provider interface used by the common coordinator. Gemini retains its tested
/// resumption/model-retirement protocol code, while using the same ordered socket transport.
@MainActor
final class RealtimeProviderSession {
    let model: RealtimeModelConfig
    private let gemini: GeminiLiveService?
    private let json: RealtimeJSONSessionService?
    /// GPT-Live. The manager also asks it for what neither socket has: WebRTC's audio and video.
    let live: GPTLiveBackend?
    var onAudioReceived: ((Data) -> Void)?
    var onTurnComplete: (() -> Void)?
    var onInterrupted: (() -> Void)?
    var onDisconnected: ((String?) -> Void)?
    var onInputTranscription: ((String) -> Void)?
    /// The wearer started speaking, as the server's voice activity detection heard it (Plan HY P1:
    /// idle activity). JSON protocols report a speech-start; Gemini Live reports the barge-in it
    /// causes (`interrupted`), which is the only speech-start that wire carries.
    var onUserSpeechStarted: (() -> Void)?
    var onOutputTranscription: ((String) -> Void)?
    var onReconnected: (() -> Void)?
    var onReconnectExhausted: (() -> Void)?
    var onToolCall: ((GeminiToolCall) -> Void)?
    var onToolCallCancellation: ((GeminiToolCallCancellation) -> Void)?
    var onOperationRejected: ((String) -> Void)?
    /// The reply to `askSilently`, with its tag (Plan OR P2).
    var onAskAnswered: ((_ tag: String, _ text: String) -> Void)?
    /// A watch mode that speaks unasked, on a Gemini Live model that does so by itself. Set before
    /// `configure`. Every other engine ignores it.
    var wantsProactiveVideo = false
    var playedAudioMilliseconds: (() -> Int)? {
        didSet { json?.playedAudioMilliseconds = playedAudioMilliseconds }
    }
    var connectionState: RealtimeConnectionState { gemini?.connectionState ?? json?.connectionState ?? live?.connectionState ?? .disconnected }
    var isModelSpeaking: Bool { gemini?.isModelSpeaking ?? json?.isModelSpeaking ?? live?.isModelSpeaking ?? false }
    var isUserSpeaking: Bool { json?.isUserSpeaking ?? live?.isUserSpeaking ?? false }
    var reconnecting: Bool { gemini?.reconnecting ?? json?.reconnecting ?? live?.reconnecting ?? false }
    var hasResumptionHandle: Bool { gemini?.hasResumptionHandle ?? false }
    var lastConnectResumedContext: Bool { gemini?.lastConnectResumedContext ?? false }
    var videoFramesSent: Int { gemini?.videoFramesSent ?? live?.videoFramesSent ?? 0 }
    var lastCloseReason: String? { gemini?.lastCloseReason }
    var inputTranscriptionIsDelta: Bool { gemini != nil }
    var hasSentAudio: Bool { json?.hasSentAudio ?? true }

    init(model: RealtimeModelConfig, liveSeams: GPTLiveBackend.Seams = .init()) {
        self.model = model
        gemini = model.profile == .geminiLiveV1 ? GeminiLiveService() : nil
        live = model.profile == .openAILiveV1 ? GPTLiveBackend(model: model, seams: liveSeams) : nil
        json = gemini == nil && live == nil ? RealtimeJSONSessionService() : nil
        gemini?.configureConnection(model)
        gemini?.onAudioReceived = { [weak self] in self?.onAudioReceived?($0) }
        gemini?.onTurnComplete = { [weak self] in self?.onTurnComplete?() }
        gemini?.onInterrupted = { [weak self] in self?.onUserSpeechStarted?(); self?.onInterrupted?() }
        gemini?.onDisconnected = { [weak self] in self?.onDisconnected?($0) }
        gemini?.onInputTranscription = { [weak self] in self?.onInputTranscription?($0) }
        gemini?.onOutputTranscription = { [weak self] in self?.onOutputTranscription?($0) }
        gemini?.onReconnected = { [weak self] in self?.onReconnected?() }
        gemini?.onReconnectExhausted = { [weak self] in self?.onReconnectExhausted?() }
        gemini?.onToolCall = { [weak self] in self?.onToolCall?($0) }
        gemini?.onToolCallCancellation = { [weak self] in self?.onToolCallCancellation?($0) }
        json?.onAudioReceived = { [weak self] in self?.onAudioReceived?($0) }
        json?.onTurnComplete = { [weak self] in self?.onTurnComplete?() }
        json?.onInterrupted = { [weak self] in self?.onInterrupted?() }
        json?.onDisconnected = { [weak self] in self?.onDisconnected?($0) }
        json?.onInputTranscription = { [weak self] in self?.onInputTranscription?($0) }
        json?.onUserSpeechStarted = { [weak self] in self?.onUserSpeechStarted?() }
        json?.onOutputTranscription = { [weak self] in self?.onOutputTranscription?($0) }
        json?.onReconnected = { [weak self] in self?.onReconnected?() }
        json?.onReconnectExhausted = { [weak self] in self?.onReconnectExhausted?() }
        json?.onOperationRejected = { [weak self] in self?.onOperationRejected?($0) }
        json?.onAskAnswered = { [weak self] in self?.onAskAnswered?($0, $1) }
        json?.onToolCall = { [weak self] call in
            self?.forwardToolCall(id: call.callId, name: call.name, argumentsJSON: call.argumentsJSON)
        }
        live?.onTurnComplete = { [weak self] in self?.onTurnComplete?() }
        live?.onInterrupted = { [weak self] in self?.onInterrupted?() }
        live?.onDisconnected = { [weak self] in self?.onDisconnected?($0) }
        live?.onInputTranscription = { [weak self] in self?.onInputTranscription?($0) }
        live?.onUserSpeechStarted = { [weak self] in self?.onUserSpeechStarted?() }
        live?.onOutputTranscription = { [weak self] in self?.onOutputTranscription?($0) }
        live?.onReconnected = { [weak self] in self?.onReconnected?() }
        live?.onReconnectExhausted = { [weak self] in self?.onReconnectExhausted?() }
        live?.onToolCall = { [weak self] call in
            self?.forwardToolCall(id: call.callID, name: call.name, argumentsJSON: call.argumentsJSON)
        }
    }
    private func forwardToolCall(id: String, name: String, argumentsJSON: String) {
        let args = argumentsJSON.data(using: .utf8).flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        } ?? [:]
        let call: [String: Any] = ["id": id, "name": name, "args": args]
        if let batch = GeminiToolCall(json: ["toolCall": ["functionCalls": [call]]]) { onToolCall?(batch) }
    }
    func configure(systemInstruction: String, toolDeclarations: [[String: Any]], recoveredContext: String? = nil) {
        let ready = connectionState == .ready
        gemini?.configure(systemInstruction: systemInstruction, toolDeclarations: toolDeclarations,
                          proactiveVideo: wantsProactiveVideo)
        json?.configure(model: model, systemInstruction: systemInstruction,
                        toolDeclarations: ToolDeclarations.openAIRealtimeTools(declarations: toolDeclarations))
        live?.configure(systemInstruction: systemInstruction,
                        declarations: ToolDeclarations.openAIRealtimeTools(declarations: toolDeclarations),
                        recovered: recoveredContext)
        if ready {
            json?.updateConfiguration()
            if let recoveredContext, !recoveredContext.isEmpty {
                gemini?.sendText(recoveredContext, completeTurn: false)
            }
        }
    }
    func connect() async -> Bool {
        if let gemini { return await gemini.connect() }
        if let live { return await live.connect() }
        return await json?.connect() ?? false
    }
    func disconnect() { gemini?.disconnect(); json?.disconnect(); live?.disconnect() }
    func sendAudio(data: Data) { gemini?.sendAudio(data: data); json?.sendAudio(data: data) }
    func setMuted(_ muted: Bool) { json?.setMuted(muted); live?.setMuted(muted) }
    func cancelResponse() { json?.cancelResponse(); live?.cancelResponse() }
    /// GPT-Live takes no pictures one at a time: its camera is a video track.
    func sendVideoFrame(image: UIImage) { gemini?.sendVideoFrame(image: image); json?.sendImage(image: image) }
    func sendHighResImage(jpegData: Data) { gemini?.sendHighResImage(jpegData: jpegData); json?.sendHighResImage(jpegData: jpegData) }
    /// - Parameter toolsAllowed: `false` for an announcement (Plan HY P3). The JSON protocols carry
    ///   it as `tool_choice: none` on that one response. **Gemini Live ignores it**: its wire has no
    ///   per-turn tool switch — `clientContent` is turns and `turnComplete`, nothing else — and the
    ///   only tool control is the setup message's, which would need a reconnect to change. So a
    ///   Gemini announcement goes out exactly as before (`LiveInjectionTests` pins the envelope).
    func sendText(_ text: String, completeTurn: Bool, toolsAllowed: Bool = true) {
        gemini?.sendText(text, completeTurn: completeTurn)
        json?.sendText(text, completeTurn: completeTurn, toolsAllowed: toolsAllowed)
        live?.sendText(text, completeTurn: completeTurn, toolsAllowed: toolsAllowed)
    }
    func updateContext(_ text: String, key: String) {
        gemini?.sendText(text, completeTurn: false)
        json?.updateContext(text, key: key)
        live?.inform(text)
    }
    func speakText(_ text: String) { json?.speakText(text) }
    /// A question the wearer hears neither asked nor answered. Only a JSON protocol that has one.
    func askSilently(_ question: String, tag: String) { json?.ask(question, tag: tag) }
    func sendToolResponse(_ response: [String: Any]) {
        if let gemini { gemini.sendToolResponse(response); return }
        guard let toolResponse = response["toolResponse"] as? [String: Any],
              let functions = toolResponse["functionResponses"] as? [[String: Any]] else { return }
        for function in functions {
            guard let id = function["id"] as? String, let output = function["response"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: output),
                  let text = String(data: data, encoding: .utf8) else { continue }
            json?.sendToolResult(id: id, output: text)
            live?.toolFinished(callID: id, output: text)
        }
    }
}
