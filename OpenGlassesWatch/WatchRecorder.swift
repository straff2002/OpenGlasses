import AVFoundation
import Foundation
import WatchConnectivity
import WatchKit

/// Records with the watch's own microphone, with or without the iPhone in reach, and sends what it
/// recorded to the phone in pieces.
///
/// Started and stopped only by the wearer. watchOS lets a recording begin only while the app is on
/// screen; once begun it carries on with the wrist down.
@MainActor
final class WatchRecorder: ObservableObject {
    enum Phase: Equatable {
        case idle
        case starting
        /// `since` is when it would have begun had nothing interrupted it, so the time counted from
        /// it is the time recorded.
        case recording(since: Date)
        case paused(recorded: TimeInterval)
    }

    @Published private(set) var phase: Phase = .idle
    /// Why it stopped, paused or didn't start. Cleared by the next press.
    @Published private(set) var message: String?
    /// Recordings the phone doesn't have all of yet.
    @Published private(set) var waitingCount = 0

    var isActive: Bool { phase != .idle }
    /// Shown first on the screen: it is recording, or has something to say.
    var isOnTop: Bool { isActive || message != nil }

    private let outbox: WatchRecordingOutbox
    private var engine: AVAudioEngine?
    private var writer: WatchPieceWriter?
    private var recording: UUID?
    private var observers: [NSObjectProtocol] = []

    /// Pieces and counts handed to the system since the app started and not yet answered. One the
    /// phone couldn't store is sent again after `answerWait`.
    private var sentPieces: [WatchRecordingWire.Piece: Date] = [:]
    private var sentFinishes: [WatchRecordingWire.Finish: Date] = [:]
    private static let answerWait: TimeInterval = 10 * 60

    /// Room for about two hours more, which leaves the watch some of its own.
    private static let leastFreeBytes: Int64 = 50_000_000

    init(directory: URL = WatchRecorder.defaultDirectory) {
        outbox = WatchRecordingOutbox(directory: directory)
        if outbox.recover() > 0 {
            message = String(localized: "Your last recording was cut short. What was recorded up to then is kept.")
        }
        waitingCount = outbox.waitingCount
        observe()
    }

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recordings", isDirectory: true)
    }

    // MARK: - The wearer's buttons

    func start() async {
        guard phase == .idle else { return }
        phase = .starting
        message = nil
        guard await AVAudioApplication.requestRecordPermission() else {
            return end(saying: String(localized: "Avenkin can't use the microphone. Allow it on your watch in Settings, Privacy & Security, Microphone."))
        }
        guard hasRoom else {
            return end(saying: String(localized: "There isn't enough space on your watch to record."))
        }
        do {
            let id = try outbox.begin(at: Date())
            recording = id
            writer = try WatchPieceWriter(
                pieceURL: { [outbox] in outbox.openPieceURL(id, number: $0) },
                onPiece: { [weak self] number in Task { @MainActor in self?.pieceEnded(number, of: id) } },
                onFailure: { [weak self] in Task { @MainActor in self?.writingFailed(id) } })
            // Before the microphone opens: the watch may hold back haptics while it records.
            WKInterfaceDevice.current().play(.start)
            try await listen()
        } catch {
            finishRecording(saying: String(localized: "Recording couldn't start. Try again."))
        }
    }

    func stop() {
        guard phase != .idle, phase != .starting else { return }
        finishRecording(saying: nil)
    }

    /// Carry on after an interruption that didn't end by itself.
    func resume() async {
        guard case .paused = phase else { return }
        message = nil
        do {
            try await listen()
            WKInterfaceDevice.current().play(.start)
        } catch {
            pause(saying: String(localized: "The microphone is still in use. Try again in a moment."))
        }
    }

    // MARK: - The microphone

    private func listen() async throws {
        let id = recording
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        guard try await session.activate(options: []) else { throw WatchPieceWriter.Failure.notStarted }
        // Stopped, or cut off, while the microphone was opening.
        guard let writer, recording == id else {
            if !isActive { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
            return
        }
        try startEngine(into: writer)
        phase = .recording(since: Date().addingTimeInterval(-writer.recorded))
    }

    private func startEngine(into writer: WatchPieceWriter) throws {
        stopEngine()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        guard input.outputFormat(forBus: 0).sampleRate > 0 else { throw WatchPieceWriter.Failure.notStarted }
        // No format of our own: one that differs from the microphone's ends the app.
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in writer.write(buffer) }
        self.engine = engine
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stopEngine()
            throw error
        }
    }

    private func stopEngine() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    /// Stop listening but keep the recording open.
    private func pause(saying reason: String) {
        guard let writer, let recording else { return }
        stopEngine()
        endPiece(of: recording, in: writer)
        phase = .paused(recorded: writer.recorded)
        message = reason
        sendWhatIsWaiting()
    }

    private func finishRecording(saying reason: String?) {
        stopEngine()
        if let recording {
            if let writer { endPiece(of: recording, in: writer) }
            let kept = outbox.finish(recording)
            message = reason ?? (kept ? nil : String(localized: "Nothing was recorded (sound)", defaultValue: "Nothing was recorded.",
                                                             comment: "A watch recording that ended with no sound in it. The English is only the words Nothing was recorded."))
        }
        writer = nil
        recording = nil
        phase = .idle
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        WKInterfaceDevice.current().play(.stop)
        sendWhatIsWaiting()
    }

    /// Keep the piece being written. One that ended by itself a moment ago may still be on its way
    /// to `pieceEnded`, so those just before it are kept here too; keeping one twice does nothing.
    private func endPiece(of recording: UUID, in writer: WatchPieceWriter) {
        guard let number = writer.endPiece() else { return }
        for piece in max(0, number - 3)...number { _ = outbox.closePiece(recording, number: piece) }
    }

    private func end(saying reason: String) {
        phase = .idle
        message = reason
        WKInterfaceDevice.current().play(.failure)
    }

    private func pieceEnded(_ number: Int, of id: UUID) {
        guard recording == id else { return }
        _ = outbox.closePiece(id, number: number)
        if hasRoom {
            sendWhatIsWaiting()
        } else {
            finishRecording(saying: String(localized: "Recording stopped because your watch is almost full. What was recorded is kept."))
        }
    }

    private func writingFailed(_ id: UUID) {
        guard recording == id else { return }
        finishRecording(saying: String(localized: "Recording stopped because it couldn't be saved. What was recorded up to then is kept."))
    }

    private var hasRoom: Bool {
        // Not the volume's `volumeAvailableCapacity`, an `Int`: 32 bits on Apple Watch Series 8 and
        // earlier, too few for the bytes a watch has free.
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        // Unknown isn't full: a write that fails ends the recording anyway.
        guard let free = attributes?[.systemFreeSize] as? NSNumber else { return true }
        return free.int64Value > Self.leastFreeBytes
    }

    // MARK: - Interruptions

    private func observe() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                    .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
                MainActor.assumeIsolated { self?.interrupted(began: began) }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.interrupted(began: true) }
            },
            // Headphones put on or taken off: the engine has stopped and its input has changed.
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.inputChanged() }
            },
        ]
    }

    private func interrupted(began: Bool) {
        if began {
            guard case .recording = phase else { return }
            pause(saying: String(localized: "Paused by a call, Siri or another app."))
            WKInterfaceDevice.current().play(.notification)
        } else if case .paused = phase {
            // watchOS may refuse while the wrist is down. Then it stays paused, and says so.
            Task {
                do {
                    try await listen()
                    message = nil
                } catch {
                    pause(saying: String(localized: "Paused. Tap Resume to carry on."))
                }
            }
        }
    }

    private func inputChanged() {
        guard case .recording = phase, let writer else { return }
        do {
            try startEngine(into: writer)
            phase = .recording(since: Date().addingTimeInterval(-writer.recorded))
        } catch {
            pause(saying: String(localized: "Paused. Tap Resume to carry on."))
            WKInterfaceDevice.current().play(.notification)
        }
    }

    // MARK: - Sending to the phone

    /// Hand the system everything the phone hasn't said it has. The system delivers it when the
    /// phone is in reach, whether or not this app is running. Safe to call at any time.
    func sendWhatIsWaiting() {
        waitingCount = outbox.waitingCount
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated else { return }
        let now = Date()
        let onTheirWay = Set(session.outstandingFileTransfers.compactMap { WatchRecordingWire.piece(from: $0.file.metadata) })
        for (piece, file) in outbox.unconfirmedPieces()
        where !onTheirWay.contains(piece) && !Self.awaitsAnswer(sentPieces[piece], now: now) {
            session.transferFile(file, metadata: WatchRecordingWire.message(piece))
            sentPieces[piece] = now
        }
        let countsOnTheirWay = Set(session.outstandingUserInfoTransfers.compactMap { WatchRecordingWire.finish(from: $0.userInfo) })
        for finish in outbox.unconfirmedFinishes()
        where !countsOnTheirWay.contains(finish) && !Self.awaitsAnswer(sentFinishes[finish], now: now) {
            session.transferUserInfo(WatchRecordingWire.message(finish))
            sentFinishes[finish] = now
        }
    }

    private static func awaitsAnswer(_ sentAt: Date?, now: Date) -> Bool {
        guard let sentAt else { return false }
        return now.timeIntervalSince(sentAt) < answerWait
    }

    /// The system gave up on a piece. It goes again the next time something is sent, not at once:
    /// what stopped it has probably not passed.
    func transferFailed(_ piece: WatchRecordingWire.Piece) {
        sentPieces[piece] = nil
    }

    func received(_ receipt: WatchRecordingWire.Receipt) {
        outbox.confirm(receipt)
        switch receipt {
        case .piece(let recording, let number):
            sentPieces = sentPieces.filter { $0.key.recording != recording || $0.key.number != number }
        case .finish(let recording):
            sentFinishes = sentFinishes.filter { $0.key.recording != recording }
        }
        waitingCount = outbox.waitingCount
    }

    #if DEBUG
    /// A recording to look at in the simulator (Debug builds only).
    func showDemo(paused: Bool) {
        phase = paused ? .paused(recorded: 754) : .recording(since: Date().addingTimeInterval(-754))
        message = paused ? String(localized: "Paused by a call, Siri or another app.") : nil
        waitingCount = 2
    }
    #endif
}
