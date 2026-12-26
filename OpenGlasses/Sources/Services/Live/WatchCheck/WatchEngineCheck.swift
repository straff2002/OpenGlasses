import Foundation
import UIKit

/// Runs one engine's way to an unasked line against its live service, on the wearer's own key,
/// and says what came back (Plan OR P2). Run by hand in the Developer panel. Neither check uses
/// the microphone, the camera or the speaker.
@MainActor
final class WatchEngineCheck: ObservableObject {
    @Published private(set) var running: WatchEngineRoute?
    @Published private(set) var results: [WatchEngineRoute: WatchEngineCheckResult] = [:]

    private let isBusy: @MainActor () -> Bool
    /// How long one reply is waited for.
    static let replyTimeout: TimeInterval = 25

    /// `isBusy` is whether a live session or an expert call is running.
    init(isBusy: @escaping @MainActor () -> Bool) {
        self.isBusy = isBusy
    }

    func run(_ route: WatchEngineRoute) async {
        guard running == nil else { return }
        running = route
        results[route] = nil
        let outcome: WatchEngineCheckResult
        if isBusy() {
            outcome = WatchEngineCheckResult(problem: String(localized: "End the live session or expert call first."))
        } else {
            switch route {
            case .openAIRealtimeAsk: outcome = await checkOpenAIRealtime()
            case .geminiProactiveVideo: outcome = await checkGeminiLive()
            }
        }
        results[route] = outcome
        running = nil
    }

    // MARK: - The models

    /// A saved model on OpenAI's current Realtime protocol, the one Live uses first.
    nonisolated static func openAIRealtimeModel() -> RealtimeModelConfig? {
        candidates(for: .openaiRealtime).first { $0.profile == .openAIRealtimeV1 && Self.hasKey($0) }
    }

    /// A saved Gemini Live model that takes proactive video. The app's own entry picks its model
    /// as a session starts, so it is not one.
    nonisolated static func geminiProactiveModel() -> RealtimeModelConfig? {
        candidates(for: .geminiLive).first {
            $0.profile == .geminiLiveV1 && $0.id != RealtimeModelConfig.legacyGeminiID
                && GeminiLiveProactivity.takesVideo($0.model) && Self.hasKey($0)
        }
    }

    private nonisolated static func candidates(for mode: AppMode) -> [RealtimeModelConfig] {
        [Config.realtimeModel(for: mode)].compactMap { $0 } + Config.savedRealtimeModels
    }

    private nonisolated static func hasKey(_ model: RealtimeModelConfig) -> Bool {
        !model.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - OpenAI Realtime

    private func checkOpenAIRealtime() async -> WatchEngineCheckResult {
        guard let model = Self.openAIRealtimeModel() else {
            return WatchEngineCheckResult(problem: String(localized: "Add an OpenAI Realtime model with its API key first."))
        }
        guard let picture = WatchCheckPicture.jpeg() else {
            return WatchEngineCheckResult(problem: String(localized: "The phone couldn't draw the test picture."))
        }
        let service = RealtimeJSONSessionService()
        defer { service.disconnect() }
        service.configure(model: model, systemInstruction: WatchAskCheckScript.instructions)

        var reading = WatchAskCheckReading()
        var asking = true
        let reply = WatchCheckWait()
        let turn = WatchCheckWait()
        service.onAudioReceived = { data in
            if asking { reading.soundBytesWhileAsking += data.count } else { reading.lineSpoken = true }
        }
        service.onTurnComplete = {
            if asking { reading.turnsEndedWhileAsking += 1 } else { turn.finish("") }
        }
        service.onOutputTranscription = { text in if !asking { reading.lineTranscript += text } }
        service.onUsage = { reading.usage.append(.init(tokensIn: $0, tokensOut: $1)) }
        service.onAskAnswered = { tag, text in reply.finish(text, tag: tag) }

        guard await service.connect() else {
            if case .error(let message) = service.connectionState { return WatchEngineCheckResult(problem: message) }
            return WatchEngineCheckResult(problem: String(localized: "Could not connect to the realtime service."))
        }
        service.sendHighResImage(jpegData: picture)

        service.ask(WatchAskCheckScript.seenQuestion, tag: WatchSilentAsk.tag(1))
        reading.seenReply = await reply.value(tag: WatchSilentAsk.tag(1), seconds: Self.replyTimeout)
        service.ask(WatchAskCheckScript.unseenQuestion, tag: WatchSilentAsk.tag(2))
        reading.unseenReply = await reply.value(tag: WatchSilentAsk.tag(2), seconds: Self.replyTimeout)

        asking = false
        var line = WatchAskCheckScript.fallbackLine
        if let seen = reading.seenReply, case .line(let own) = WatchCueReply.read(seen) { line = own }
        service.sendText(WatchModeInstructions.sayExactly(line), completeTurn: true, toolsAllowed: false)
        _ = await turn.value(tag: nil, seconds: Self.replyTimeout)
        return reading.result
    }

    // MARK: - Gemini Live

    private func checkGeminiLive() async -> WatchEngineCheckResult {
        guard let model = Self.geminiProactiveModel() else {
            return WatchEngineCheckResult(problem: String(localized: "Add Gemini Live 1 or Gemini 4 Live as a live model of your own first."))
        }
        let service = GeminiLiveService()
        defer { service.disconnect() }
        service.configureConnection(model)
        service.configure(systemInstruction: "This is a connection check. Stay silent.", toolDeclarations: [],
                          proactiveVideo: true)
        let accepted = await service.connect()
        typealias Row = WatchEngineCheckResult.Row
        var rows = [
            Row(label: String(localized: "Model"), value: model.model),
            Row(label: String(localized: "Proactive video asked for"),
                value: service.setupAskedForProactiveVideo ? String(localized: "Yes") : String(localized: "No")),
            Row(label: String(localized: "Setup accepted"),
                value: accepted ? String(localized: "Yes") : String(localized: "No")),
        ]
        if !accepted, let reason = service.lastCloseReason, !reason.isEmpty {
            rows.append(Row(label: String(localized: "Close reason"), value: WatchAskCheckReading.shown(reason)))
        }
        return WatchEngineCheckResult(rows: rows, passed: accepted && service.setupAskedForProactiveVideo)
    }
}

/// One reply waited for, with a time limit. A reply that comes under another tag is ignored.
@MainActor
private final class WatchCheckWait {
    private var continuation: CheckedContinuation<String?, Never>?
    private var wanted: String?
    private var generation = 0

    func value(tag: String?, seconds: TimeInterval) async -> String? {
        generation += 1
        let mine = generation
        wanted = tag
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, self.generation == mine else { return }
                self.resolve(nil)
            }
        }
    }

    func finish(_ text: String, tag: String? = nil) {
        guard tag == wanted else { return }
        resolve(text)
    }

    private func resolve(_ value: String?) {
        let waiting = continuation
        continuation = nil
        generation += 1
        waiting?.resume(returning: value)
    }
}

/// The picture the OpenAI Realtime check shows: a red circle on white, drawn here. Nothing from
/// the camera.
enum WatchCheckPicture {
    @MainActor static func jpeg() -> Data? {
        let size = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.red.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 136, y: 136, width: 240, height: 240))
        }
        return image.jpegData(compressionQuality: 0.8)
    }
}
