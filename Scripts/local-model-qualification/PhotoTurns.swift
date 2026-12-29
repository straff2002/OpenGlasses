import AVFoundation
import Foundation
import UIKit

/// A drawn picture for one photo turn (Plan PG): some red circles on grey, 1 to 5 of them, in a
/// shape that changes from turn to turn, as the wearer's photos do. Drawn, so no photo of anyone or
/// anywhere is needed, and the right answer is known.
struct PhotoTurnPicture {
    let circles: Int
    let size: CGSize

    init(turn: Int) {
        circles = 1 + (turn * 3) % 5
        let sizes = [CGSize(width: 1512, height: 2016), CGSize(width: 1280, height: 720), CGSize(width: 720, height: 1280)]
        size = sizes[turn % sizes.count]
    }

    func jpeg() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.8, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.red.setFill()
            let step = size.width / CGFloat(circles + 1)
            let side = min(step, size.height) * 0.6
            for index in 1...circles {
                context.cgContext.fillEllipse(in: CGRect(x: step * CGFloat(index) - side / 2,
                                                         y: size.height / 2 - side / 2, width: side, height: side))
            }
        }
        return picture.jpegData(compressionQuality: 0.85) ?? Data()
    }

    func isAnswered(by reply: String) -> Bool {
        let words = ["one", "two", "three", "four", "five"]
        let said = reply.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return said.contains(String(circles)) || said.contains(words[circles - 1])
    }
}

/// Plays silence, so iOS leaves this app running while the phone is locked, as the app's own audio
/// session does while it listens. Only for `--cpu --photo-turns`.
@MainActor
final class BackgroundKeepAlive {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()

    func start() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, options: .mixWithOthers)
        try session.setActive(true)
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        silence.frameLength = silence.frameCapacity
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        player.scheduleBuffer(silence, at: nil, options: .loops)
        player.play()
    }

    func stop() {
        player.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false)
    }
}

/// Documents/photo-turns.jsonl: counts, times and memory. No reply is kept.
@MainActor
struct PhotoTurnLog {
    private struct Line: Encodable {
        var model: String
        var turn: Int
        var state: String
        var seconds: Double?
        var replyCharacters: Int?
        var right: Bool?
        var error: String?
        /// Whether the model was loaded with nothing on the GPU (`--cpu`).
        var cpu: Bool
        /// The app was in the background when the line was written: the phone was locked.
        var background: Bool
        /// GGUF only: prompt tokens, how many of them the photo took, and the seconds spent encoding
        /// the photo, reading the whole prompt (encoding included) and writing the reply.
        var promptTokens: Int?
        var photoTokens: Int?
        var encodeSeconds: Double?
        var promptSeconds: Double?
        var generatedTokens: Int?
        var generateSeconds: Double?
        var footprintMegabytes: Int
        var thermal: Int
        var at: Date
    }

    let modelID: String
    let cpu: Bool
    private let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("photo-turns.jsonl")

    init(modelID: String, cpu: Bool = false) {
        self.modelID = modelID
        self.cpu = cpu
    }

    func started(_ turn: Int) { write(turn, "started") }

    func finished(_ turn: Int, seconds: Double, characters: Int, right: Bool, stats: LocalGenerationStats? = nil) {
        write(turn, "finished", seconds: seconds, characters: characters, right: right, stats: stats)
    }

    func failed(_ turn: Int, seconds: Double, error: Error) {
        write(turn, "failed", seconds: seconds, error: String(describing: type(of: error)))
    }

    private func write(_ turn: Int, _ state: String, seconds: Double? = nil, characters: Int? = nil,
                       right: Bool? = nil, error: String? = nil, stats: LocalGenerationStats? = nil) {
        let line = Line(model: modelID, turn: turn, state: state, seconds: seconds, replyCharacters: characters,
                        right: right, error: error, cpu: cpu,
                        background: UIApplication.shared.applicationState == .background,
                        promptTokens: stats?.promptTokens, photoTokens: stats?.photoTokens,
                        encodeSeconds: stats?.photoSeconds, promptSeconds: stats?.promptSeconds,
                        generatedTokens: stats?.generatedTokens, generateSeconds: stats?.generateSeconds,
                        footprintMegabytes: Int(MemoryHeadroom.appFootprintBytes() / 1_048_576),
                        thermal: ProcessInfo.processInfo.thermalState.rawValue, at: Date())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let encoded = try? encoder.encode(line) else { return }
        let row = encoded + Data("\n".utf8)
        guard let handle = try? FileHandle(forWritingTo: url) else {
            try? row.write(to: url)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: row)
        // On the disk before the next turn: the process may not live to close the file.
        try? handle.synchronize()
    }
}
