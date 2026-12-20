import AVFoundation
import SwiftUI

/// Records the owner reading the test phrases, in the same shape the bench reads (`Clip`).
/// After Stop it keeps listening for three more seconds: an end-of-turn detector is judged on what
/// it does with the sound that follows.
@MainActor
final class Recorder: ObservableObject {
    struct Phrase: Decodable, Identifiable { var id: String; var text: String; var note: String? }
    enum Mic: String, CaseIterable { case phone = "Phone", glasses = "Glasses" }
    enum Place: String, CaseIterable { case quiet = "Quiet", noisy = "Noisy" }
    enum State { case ready, recording, tail }

    let phrases: [Phrase] = {
        guard let url = Bundle.main.url(forResource: "phrases", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Phrase].self, from: data)) ?? []
    }()

    @Published var mic = Mic.phone { didSet { if mic != oldValue { configure() } } }
    @Published var place = Place.quiet { didSet { index = firstUnrecorded } }
    @Published var index = 0
    @Published var state = State.ready
    @Published var message = ""
    @Published private(set) var clips: [Clip] = []

    private let engine = AVAudioEngine()
    private var sink: Sink?
    private var began = Date()
    private var route = ""

    /// The file being written. Touched by the audio thread, so it has its own lock.
    private final class Sink: @unchecked Sendable {
        let lock = NSLock()
        var file: AVAudioFile?
        var frames: AVAudioFramePosition = 0
        var failed: Error?
        func write(_ buffer: AVAudioPCMBuffer) {
            lock.lock(); defer { lock.unlock() }
            guard let file else { return }
            do { try file.write(from: buffer); frames += AVAudioFramePosition(buffer.frameLength) } catch { failed = error }
        }
        func close() -> AVAudioFramePosition { lock.lock(); defer { lock.unlock() }; file = nil; return frames }
    }

    private var manifest: URL { ClipStore.recordings.appendingPathComponent("manifest.json") }
    private var condition: String { "\(mic.rawValue)-\(place.rawValue)".lowercased() }
    private func path(_ phrase: Phrase) -> String { "\(condition)-\(phrase.id).wav" }
    func isRecorded(_ phrase: Phrase) -> Bool { clips.contains { $0.path == path(phrase) } }
    private var firstUnrecorded: Int { phrases.firstIndex { !isRecorded($0) } ?? 0 }
    var doneHere: Int { phrases.filter(isRecorded).count }

    func open() {
        try? FileManager.default.createDirectory(at: ClipStore.recordings, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: manifest) { clips = (try? JSONDecoder().decode([Clip].self, from: data)) ?? [] }
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            guard await AVAudioApplication.requestRecordPermission() else { message = "Allow the microphone in Settings to record."; return }
            configure()
        }
    }

    private func configure() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: mic == .glasses ? [.allowBluetoothHFP] : [])
            try session.setActive(true)
            let wanted: AVAudioSession.Port = mic == .glasses ? .bluetoothHFP : .builtInMic
            if let port = session.availableInputs?.first(where: { $0.portType == wanted }) {
                try session.setPreferredInput(port)
                message = ""
            } else {
                message = mic == .glasses ? "No glasses microphone found. Put the glasses on and connect them, then choose Glasses again." : "No phone microphone found."
            }
        } catch { message = "Could not set up the microphone: \(error.localizedDescription)" }
        index = firstUnrecorded
    }

    func start() {
        guard state == .ready, phrases.indices.contains(index) else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            let wanted: AVAudioSession.Port = mic == .glasses ? .bluetoothHFP : .builtInMic
            guard session.currentRoute.inputs.first?.portType == wanted else {
                message = "The \(mic.rawValue.lowercased()) microphone is not in use yet. Choose it again, or check the glasses are connected."
                return
            }
            route = session.currentRoute.inputs.first?.portName ?? ""
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            let sink = Sink()
            let url = ClipStore.recordings.appendingPathComponent(path(phrases[index]))
            sink.file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
            let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false)
            input.installTap(onBus: 0, bufferSize: 2048, format: mono) { buffer, _ in sink.write(buffer) }
            engine.prepare()
            try engine.start()
            self.sink = sink
            began = Date()
            message = ""
            state = .recording
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            message = "Could not start recording: \(error.localizedDescription)"
        }
    }

    func stop() {
        guard state == .recording else { return }
        let split = Date().timeIntervalSince(began)
        state = .tail
        Task {
            try? await Task.sleep(for: .seconds(3))
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            let phrase = phrases[index], name = path(phrase)
            let rate = engine.inputNode.outputFormat(forBus: 0).sampleRate
            let failed = sink?.failed
            let frames = sink?.close() ?? 0
            sink = nil
            state = .ready
            guard failed == nil, frames > 0 else { message = "Nothing was recorded. Try that one again."; return }
            clips.removeAll { $0.path == name }
            clips.append(Clip(id: phrase.id, part: "recording", voice: route, cond: condition, path: name, tail: nil, split: split,
                              ref: phrase.text.replacingOccurrences(of: " ... ", with: " "), speechStart: nil, speechEnd: nil,
                              seconds: Double(frames) / max(rate, 1), pauseMs: phrase.note == nil ? nil : 1))
            do { try JSONEncoder().encode(clips).write(to: manifest) } catch { message = "Could not save the list: \(error.localizedDescription)" }
            if index + 1 < phrases.count { index += 1 }
        }
    }
}

struct RecordView: View {
    @StateObject private var recorder = Recorder()

    var body: some View {
        VStack(spacing: 20) {
            Picker("Microphone", selection: $recorder.mic) { ForEach(Recorder.Mic.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
            Picker("Place", selection: $recorder.place) { ForEach(Recorder.Place.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
            Text("\(recorder.doneHere) of \(recorder.phrases.count) recorded here").font(.footnote).foregroundStyle(.secondary)
            Spacer()
            if recorder.phrases.indices.contains(recorder.index) {
                let phrase = recorder.phrases[recorder.index]
                Text(phrase.text).font(.title.bold()).multilineTextAlignment(.center)
                if let note = phrase.note { Text(note).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                if recorder.isRecorded(phrase) { Label("Recorded", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            Spacer()
            if !recorder.message.isEmpty { Text(recorder.message).font(.callout).multilineTextAlignment(.center) }
            Button {
                recorder.state == .recording ? recorder.stop() : recorder.start()
            } label: {
                Text(recorder.state == .ready ? "Record" : recorder.state == .recording ? "Stop" : "Wait, still listening")
                    .font(.title2.bold()).frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            .tint(recorder.state == .recording ? .red : .accentColor)
            .disabled(recorder.state == .tail)
            HStack {
                Button("Back") { recorder.index = max(0, recorder.index - 1) }
                Spacer()
                Button("Next") { recorder.index = min(recorder.phrases.count - 1, recorder.index + 1) }
            }
            .disabled(recorder.state != .ready)
            Text("Tap Record, read the phrase as you would on a job, then tap Stop. It listens for three seconds more. Nothing leaves this phone.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding()
        .disabled(recorder.state == .tail)
        .onAppear { recorder.open() }
    }
}
