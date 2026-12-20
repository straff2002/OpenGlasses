import CoreML
import Foundation
import ParakeetKit
import Speech
import SwiftUI

/// Runs what the launch arguments ask for and writes one JSON file per engine and phase to
/// Documents/results. See README.md for the arguments.
@MainActor
final class Runner: ObservableObject {
    @Published var status = "Idle"
    @Published var log: [String] = []

    struct Row: Codable {
        var clip: Clip
        var outcome: Outcome?
        var turn: ParakeetEouEngine.Turn?
        var error: String?
    }

    struct Report: Codable {
        var phase: String
        var engine: String
        var source: String
        var device = Meters.machine
        var osBuild = Meters.osBuild
        var started = Date()
        var loadSeconds: Double?
        var debounceMs: Int?
        var meters: Meters.Reading?
        var rows: [Row] = []
        var facts: [String: [String: Int]]?
        var numbers: [String: Double]?
        /// Languages each Apple recogniser offers on this phone.
        var languages: [String: [String]]?
        var error: String?
    }

    private let arguments = ProcessInfo.processInfo.arguments
    var wantsRun: Bool { value("--run") != nil }
    private var began = false

    private func value(_ flag: String) -> String? {
        guard let at = arguments.firstIndex(of: flag), at + 1 < arguments.count else { return nil }
        return arguments[at + 1]
    }
    private func list(_ flag: String) -> [String]? { value(flag)?.split(separator: ",").map(String.init) }

    func start() {
        guard wantsRun, !began else { return }
        began = true
        UIApplication.shared.isIdleTimerDisabled = true
        // iOS stops a hidden app using the graphics chip, so a run that left the screen is void.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.say("FAILED left the screen") }
        }
        Task { await run() }
    }

    private func say(_ line: String) {
        status = line
        log.append(line)
        let data = Data((log.joined(separator: "\n") + "\n").utf8)
        try? data.write(to: results.appendingPathComponent("progress.txt"))
    }

    private var results: URL {
        let url = ClipStore.documents.appendingPathComponent("results", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func save(_ report: Report) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let suffix = report.debounceMs.map { "-\($0)ms" } ?? ""
        let name = "\(report.source)-\(report.phase)-\(report.engine)\(suffix).json"
        do { try encoder.encode(report).write(to: results.appendingPathComponent(name)) } catch { say("Could not save \(name): \(error)") }
    }

    // MARK: - Engines

    static let names = ["parakeet-v3", "parakeet-v3-vocabulary", "parakeet-ultra", "parakeet-eou-160ms", "parakeet-eou-320ms",
                        "speech-analyzer", "sf-speech-on-device",
                        "speech-analyzer-words", "speech-analyzer-codes", "sf-speech-words", "sf-speech-codes", "parakeet-v3-gpu"]

    private func words(_ file: String) throws -> [String] {
        try JSONDecoder().decode([String].self, from: Data(contentsOf: ClipStore.synthetic.appendingPathComponent(file)))
    }

    private func make(_ name: String) throws -> any BenchEngine {
        let v3 = "parakeet-tdt-0.6b-v3-coreml"
        switch name {
        case "parakeet-v3": return ParakeetBatchEngine(name: name, folder: v3, version: .v3)
        case "parakeet-v3-gpu": return ParakeetBatchEngine(name: name, folder: v3, version: .v3, encoderUnits: .cpuAndGPU)
        case "parakeet-v3-vocabulary":
            return ParakeetBatchEngine(name: name, folder: v3, version: .v3, vocabulary: try words("vocabulary.json"))
        case "parakeet-ultra": return ParakeetBatchEngine(name: name, folder: "parakeet-ultra-coreml", version: .ultra)
        case "parakeet-eou-160ms": return ParakeetEouEngine(chunk: .ms160)
        case "parakeet-eou-320ms": return ParakeetEouEngine(chunk: .ms320)
        case "speech-analyzer": return AnalyzerEngine(name: name)
        case "speech-analyzer-words": return AnalyzerEngine(name: name, words: try words("words-app.json"))
        case "speech-analyzer-codes": return AnalyzerEngine(name: name, words: try words("words-codes.json"))
        case "sf-speech-on-device": return LegacySpeechEngine(name: name)
        case "sf-speech-words": return LegacySpeechEngine(name: name, words: try words("words-app.json"))
        case "sf-speech-codes": return LegacySpeechEngine(name: name, words: try words("words-codes.json"))
        default: throw BenchError.missing("unknown engine \(name)")
        }
    }

    // MARK: - Phases

    private func run() async {
        let source = value("--source") ?? "synthetic"
        let phases = list("--run") ?? []
        let engines = list("--engines") ?? Self.names.filter { $0 != "parakeet-v3-gpu" }
        say("Free space \(String(format: "%.1f", Meters.freeDiskGB)) GB, \(Meters.machine) \(Meters.osBuild)")
        do {
            var clips = try ClipStore.load(from: source == "recordings" ? ClipStore.recordings : ClipStore.synthetic)
            if let limit = value("--limit").flatMap(Int.init) { clips = Array(clips.prefix(limit)) }
            for phase in phases {
                switch phase {
                case "facts": await facts()
                case "accuracy": for name in engines { await text(name, phase: phase, source: source, clips: clips, paced: false) }
                case "paced": for name in engines { await text(name, phase: phase, source: source, clips: Self.sample(clips), paced: true) }
                case "turns": await turns(source: source, clips: clips)
                case "companion": await companion(engines + (engines.contains("parakeet-v3") ? ["parakeet-v3-gpu"] : []), clips: clips)
                default: say("Unknown phase \(phase)")
                }
            }
            say("DONE")
        } catch { say("FAILED \(error)") }
    }

    /// Clips for runs at speaking speed: 16 ordinary and 8 with a pause, spread over the phrases,
    /// voices and conditions.
    private static func sample(_ clips: [LoadedClip]) -> [LoadedClip] {
        func spread(_ part: [LoadedClip], _ count: Int) -> [LoadedClip] {
            guard part.count > count else { return part }
            let step = part.count / count
            return (0..<count).map { part[$0 * step + $0 % min(step, 8)] }
        }
        guard clips.count > 24 else { return clips }
        return spread(clips.filter { $0.clip.pauseMs == nil }, 16) + spread(clips.filter { $0.clip.pauseMs != nil }, 8)
    }

    /// Let the phone cool before a timed phase, for two minutes at most unless told otherwise.
    private func settle(minutes: Int = 2) async {
        for _ in 0..<(minutes * 12) where ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            say("Waiting for the phone to cool")
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// Core ML's plan for each model, then a first and a second load of each engine. The first load
    /// after an install compiles for the Neural Engine, which is what a new user would wait for.
    private func facts() async {
        var report = Report(phase: "facts", engine: "all", source: "models")
        var placements: [String: [String: Int]] = [:], numbers: [String: Double] = [:]
        let analyzer = await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
        let onDevice = SFSpeechRecognizer.supportedLocales()
            .filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }.map { $0.identifier(.bcp47) }.sorted()
        report.languages = ["SpeechAnalyzer": analyzer, "SFSpeechRecognizer on-device": onDevice]
        save(report)
        for name in Self.names {
            say("First load, \(name)")
            do {
                for attempt in ["first", "second"] {
                    let engine = try make(name), began = Date()
                    try await engine.load()
                    numbers["\(name) \(attempt) load"] = Date().timeIntervalSince(began)
                    await engine.unload()
                }
            } catch { numbers["\(name) failed"] = 1; say("\(name): \(error)") }
            report.numbers = numbers; save(report)
        }
        let models: [(String, String, MLComputeUnits)] = [
            ("v3 encoder", "parakeet-tdt-0.6b-v3-coreml/Encoder.mlmodelc", .cpuAndNeuralEngine),
            ("v3 decoder", "parakeet-tdt-0.6b-v3-coreml/Decoder.mlmodelc", .cpuAndNeuralEngine),
            ("v3 joint", "parakeet-tdt-0.6b-v3-coreml/JointDecisionv3.mlmodelc", .cpuAndNeuralEngine),
            ("ultra encoder", "parakeet-ultra-coreml/Encoder.mlmodelc", .cpuAndNeuralEngine),
            ("eou 160 encoder", ParakeetEouEngine.folder(.ms160) + "/streaming_encoder.mlmodelc", .cpuAndNeuralEngine),
            ("eou 320 encoder", ParakeetEouEngine.folder(.ms320) + "/streaming_encoder.mlmodelc", .cpuAndNeuralEngine),
        ]
        for (label, path, units) in models {
            say("Placement, \(label)")
            do { placements[label] = try await Placement.count(ParakeetBatchEngine.directory(path), units: units) } catch { say("\(label): \(error)") }
            report.facts = placements; save(report)
        }
    }

    private func text(_ name: String, phase: String, source: String, clips: [LoadedClip], paced: Bool) async {
        await settle()
        var report = Report(phase: phase, engine: name, source: source)
        let meters = Meters()
        do {
            let engine = try make(name), began = Date()
            try await engine.load()
            report.loadSeconds = Date().timeIntervalSince(began)
            _ = try? await engine.run(clips[0].body, paced: false) // warm, uncounted
            for (index, clip) in clips.enumerated() {
                if index % 20 == 0 { say("\(phase) \(name) \(index)/\(clips.count)") }
                do { report.rows.append(Row(clip: clip.clip, outcome: try await engine.run(clip.body, paced: paced))) } catch {
                    report.rows.append(Row(clip: clip.clip, error: "\(error)"))
                }
            }
            await engine.unload()
        } catch { report.error = "\(error)"; say("\(phase) \(name): \(error)") }
        report.meters = meters.finish()
        save(report)
    }

    /// When the streaming model calls a turn over: at its first signal, and at two waits after it.
    private func turns(source: String, clips: [LoadedClip]) async {
        for chunk in [StreamingChunkSize.ms160, .ms320] {
            for debounce in [0, 640, 1280] {
                await settle()
                let engine = ParakeetEouEngine(chunk: chunk, debounceMs: debounce)
                var report = Report(phase: "turns", engine: engine.name, source: source, debounceMs: debounce)
                let meters = Meters()
                do {
                    try await engine.load()
                    for (index, clip) in clips.enumerated() {
                        if index % 40 == 0 { say("turns \(engine.name) \(debounce) ms \(index)/\(clips.count)") }
                        report.rows.append(Row(clip: clip.clip, turn: try await engine.turn(clip)))
                    }
                } catch { report.error = "\(error)"; say("turns \(engine.name): \(error)") }
                await engine.unload()
                report.meters = meters.finish()
                save(report)
            }
        }
    }

    /// The language model alone and beside each recogniser, in short turns, so a phone that slows as
    /// it warms slows both halves of a pair alike. `score.py` compares pair by pair.
    private func companion(_ engines: [String], clips: [LoadedClip]) async {
        let companion = Companion()
        let some = Array(clips.filter { $0.clip.seconds < 8 }.prefix(120))
        do {
            say("Loading the language model")
            try await companion.load()
        } catch { say("companion: \(error)"); return }

        func loop(_ engine: any BenchEngine, seconds: Double, paced: Bool) async throws -> (latency: [Double], from: Date, to: Date) {
            let from = Date()
            var latency: [Double] = [], index = 0
            while Date().timeIntervalSince(from) < seconds {
                let body = some[(index * 7) % some.count].body
                latency.append(try await engine.run(body, paced: paced).finalSeconds)
                index += 1
            }
            return (latency, from, Date())
        }
        func modelAlone(_ seconds: Double) async throws -> Double {
            let from = Date()
            try await Task.sleep(for: .seconds(seconds))
            return companion.rate(from: from, to: Date())
        }
        func median(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }

        for name in engines {
            await settle(minutes: 6)
            say("companion \(name)")
            var report = Report(phase: "companion", engine: name, source: "synthetic")
            let meters = Meters()
            do {
                let engine = try make(name)
                try await engine.load()
                _ = try await engine.run(some[0].body, paced: false)
                var n: [String: Double] = [:]
                n["engine alone, flat out, median s"] = median(try await loop(engine, seconds: 6, paced: false).latency)
                companion.start()
                try await Task.sleep(for: .seconds(3)) // past the prompt
                var delays: [Bool: [Double]] = [:]
                for (paced, pairs, span) in [(true, 4, 6.0), (false, 6, 4.0)] {
                    for pair in 1...pairs {
                        let label = "\(paced ? "paced" : "flat out") \(pair)"
                        n["\(label) model alone, tok/s"] = try await modelAlone(span)
                        let both = try await loop(engine, seconds: span, paced: paced)
                        n["\(label) together, tok/s"] = companion.rate(from: both.from, to: both.to)
                        delays[paced, default: []] += both.latency
                    }
                }
                n["together, paced, median s"] = median(delays[true] ?? [])
                n["together, flat out, median s"] = median(delays[false] ?? [])
                await companion.stop()
                report.numbers = n
                await engine.unload()
            } catch { await companion.stop(); report.error = "\(error)"; say("companion \(name): \(error)") }
            report.meters = meters.finish()
            save(report)
        }
        companion.unload()
    }
}
