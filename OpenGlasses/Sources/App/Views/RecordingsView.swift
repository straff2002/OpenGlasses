import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Every audio recording: the list, its search, import, and the record/stop control.
struct RecordingsView: View {
    @ObservedObject var store: RecordedSessionStore
    @ObservedObject var controller: SessionRecorderController
    @ObservedObject var audioRecorder: AudioRecordingService
    /// What is still on its way from the watch.
    @ObservedObject private var watchRecordings: WatchRecordingReceiver
    /// The one to add without the rest, while that is being confirmed.
    @State private var toFileUnfinished: WatchRecordingInbox.Arrival?
    @State private var recordingError: String?
    /// Plan GB P4 (decision 4): the glasses videos filed in the app's Recordings folder. Listed here
    /// rather than exposing Documents to the Files app, which would expose transcripts too.
    @State private var videos: [RecordedVideo] = []
    @State private var query = ""
    /// The last finished search, or nil when nothing is being searched for.
    @State private var hits: [RecordingSearch.Hit]?
    @State private var picksFile = false
    @State private var isImporting = false
    @State private var importError: String?

    init(store: RecordedSessionStore, controller: SessionRecorderController, audioRecorder: AudioRecordingService) {
        self.store = store
        self.controller = controller
        self.audioRecorder = audioRecorder
        self.watchRecordings = controller.watchRecordings
    }

    /// What a search is of. The recordings count only while there is one: a transcript landing then
    /// can add a match.
    private struct SearchKey: Equatable {
        let query: String
        let sessions: [RecordedSession]
    }

    private var searchKey: SearchKey { SearchKey(query: query, sessions: query.isEmpty ? [] : store.sessions) }

    var body: some View {
        Group {
            if store.sessions.isEmpty && videos.isEmpty && watchRecordings.arrivals.isEmpty {
                ContentUnavailableView(
                    "No recordings yet",
                    systemImage: "waveform",
                    description: Text("Tap the record button to record a meeting, or import an audio file. Recordings and their transcripts appear here.")
                )
            } else {
                list
            }
        }
        .onAppear {
            videos = RecordedVideo.list(in: RecordingFiler.defaultRecordingsDirectory)
            // Done at launch too, but the list can't be read then if the phone was locked.
            store.addUnlistedRecordings()
            watchRecordings.refresh()
        }
        .navigationTitle("Recordings")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                importButton
            }
            ToolbarItem(placement: .topBarTrailing) {
                recordButton
            }
        }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): importFile(url)
            case .failure: importError = String(localized: "That file couldn't be opened.")
            }
        }
        .alert("Not added to Recordings", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
        .confirmationDialog("Add without the rest?", isPresented: Binding(
            get: { toFileUnfinished != nil },
            set: { if !$0 { toFileUnfinished = nil } }
        ), titleVisibility: .visible, presenting: toFileUnfinished) { arrival in
            Button("Add What Has Arrived") {
                Task { await watchRecordings.fileWithoutTheRest(arrival.id) }
            }
        } message: { _ in
            Text("Anything of this recording still on your watch will be left out.")
        }
        .alert("Recording failed", isPresented: Binding(
            get: { recordingError != nil },
            set: { if !$0 { recordingError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(recordingError ?? "")
        }
    }

    private var hitsBySession: [UUID: RecordingSearch.Hit]? {
        guard let hits else { return nil }
        return Dictionary(hits.map { ($0.sessionID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var list: some View {
        List {
            SearchHelpLine("Search titles and transcripts", query: query)
            if hits == nil, !watchRecordings.arrivals.isEmpty { arrivingSection }
            let found = hitsBySession
            let words = ConversationSearch.words(in: query)
            // One snapshot for the rows and the swipe (see `ListDeletion`).
            let sessions = store.sessions.filter { found == nil || found?[$0.id] != nil }
            if !sessions.isEmpty {
                Section {
                    ForEach(sessions) { session in
                        NavigationLink {
                            RecordedSessionDetailView(
                                session: session,
                                store: store,
                                controller: controller,
                                openAt: found?[session.id]?.line?.start
                            )
                        } label: {
                            RecordedSessionRow(session: session, excerpt: found?[session.id]?.excerpt,
                                               words: words)
                        }
                    }
                    .onDelete { offsets in deleteSessions(at: offsets, in: sessions) }
                }
            }
            // A video has no transcript here to search.
            if !videos.isEmpty, hits == nil {
                Section("Videos") {
                    ForEach(videos) { video in
                        NavigationLink {
                            RecordedVideoDetailView(video: video)
                        } label: {
                            RecordedVideoRow(video: video)
                        }
                    }
                }
            }
        }
        .overlay {
            if hits?.isEmpty == true { ContentUnavailableView.search(text: query) }
        }
        .searchable(text: $query)
        .task(id: searchKey) { await search() }
    }

    /// Recordings the watch has not sent all of.
    private var arrivingSection: some View {
        let arrivals = watchRecordings.arrivals
        return Section {
            ForEach(arrivals) { arrival in
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text(RecordedSession.defaultTitle(at: arrival.startedAt))
                            .font(.headline)
                    } icon: {
                        Image(systemName: "applewatch")
                    }
                    Text(arrival.pieceCount.map {
                        String(localized: "Arriving: part \(arrival.numbers.count) of \($0)",
                               comment: "A recording made on the watch, sent to the phone in parts: how many have come, and how many there are.")
                    } ?? String(localized: "Parts arrived so far: \(arrival.numbers.count)",
                                comment: "A recording made on the watch, sent to the phone in parts, whose full length isn't known yet."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if arrival.hasStalled(at: Date()) {
                        Button("Add What Has Arrived") { toFileUnfinished = arrival }
                            .font(.subheadline)
                    }
                }
                .padding(.vertical, 2)
            }
            .onDelete { offsets in
                ListDeletion.ids(at: offsets, in: arrivals).forEach(watchRecordings.discard)
            }
        } header: {
            Text(verbatim: BetaMark.name(String(localized: "From Your Watch")))
        } footer: {
            Text("Keep your watch near your iPhone, with Avenkin open on the watch, to finish sooner.")
        }
    }

    private func search() async {
        let typed = query
        guard !ConversationSearch.words(in: typed).isEmpty else {
            hits = nil
            return
        }
        // Wait for a pause in the typing; the next key cancels this.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let found = await RecordingSearch.hits(for: typed, in: store.sessions)
        guard !Task.isCancelled else { return }
        hits = found
    }

    private func importFile(_ url: URL) {
        isImporting = true
        Task {
            defer { isImporting = false }
            do {
                try await controller.importRecording(from: url)
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private var importButton: some View {
        Button {
            picksFile = true
        } label: {
            if isImporting {
                ProgressView()
            } else {
                Image(systemName: "square.and.arrow.down")
            }
        }
        .disabled(isImporting)
        .accessibilityLabel("Import an audio file")
        .accessibilityValue(isImporting ? Text("Importing") : Text(verbatim: ""))
    }

    private var recordButton: some View {
        Button {
            Task {
                if controller.isRecording {
                    await controller.stop()
                } else {
                    do {
                        try await controller.start()
                    } catch {
                        recordingError = error.localizedDescription
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: controller.isRecording ? "stop.circle.fill" : "record.circle")
                if controller.isRecording {
                    Text(audioRecorder.formattedDuration)
                        .font(.system(.caption, design: .monospaced))
                }
            }
            .foregroundStyle(controller.isRecording ? OGTheme.errorLabel : Color.accentColor)
        }
        .accessibilityLabel("Record meeting")
        .accessibilityValue(controller.isRecording ? "Recording \(audioRecorder.formattedDuration)" : "Stopped")
        .accessibilityHint("Double-tap to start or stop recording.")
    }

    /// `sessions` is the snapshot the `ForEach` drew: a recording finishing or a transcript landing
    /// can change the store between the draw and the swipe.
    private func deleteSessions(at offsets: IndexSet, in sessions: [RecordedSession]) {
        let swiped = Set(ListDeletion.ids(at: offsets, in: sessions))
        for session in sessions where swiped.contains(session.id) {
            controller.cancelTranscription(for: session.id)
            store.delete(session)
        }
    }
}

/// Sheet presentation wrapper for entry points that are not already in a navigation stack.
struct RecordingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: RecordedSessionStore
    let controller: SessionRecorderController
    let audioRecorder: AudioRecordingService

    var body: some View {
        NavigationStack {
            RecordingsView(store: store, controller: controller, audioRecorder: audioRecorder)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// Shows a recording opened from outside this screen: a file just brought in, or the place an answer
/// came from.
struct RecordingSheetHost: ViewModifier {
    @ObservedObject var appState: AppState

    func body(content: Content) -> some View {
        content.sheet(item: $appState.recordingRequest) { request in
            NavigationStack {
                if let session = appState.recordedSessionStore.sessions.first(where: { $0.id == request.sessionID }) {
                    RecordedSessionDetailView(session: session, store: appState.recordedSessionStore,
                                              controller: appState.sessionRecorder, openAt: request.time)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { appState.recordingRequest = nil }
                            }
                        }
                }
            }
        }
    }
}

private struct RecordedSessionRow: View {
    let session: RecordedSession
    /// The words around a search's match, and the words searched for.
    var excerpt: String?
    var words: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.title)
                .font(.headline)

            HStack(spacing: 8) {
                Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                Text(RecordingTimeFormatter.string(from: session.duration))
                if session.source == .watch {
                    Image(systemName: "applewatch")
                        .accessibilityLabel("Recorded on your watch")
                }
                Spacer()
                TranscriptionStateBadge(state: session.state)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let excerpt {
                Text(ConversationSearch.emphasized(excerpt, words: words))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }
}

/// One recording: play it, read it, and play it from any line.
struct RecordedSessionDetailView: View {
    @ObservedObject private var store: RecordedSessionStore
    private let controller: SessionRecorderController
    private let initialSession: RecordedSession
    /// Where in the recording to open: the line a search found, or an answer came from.
    private let openAt: TimeInterval?
    @StateObject private var playback: RecordingPlaybackController
    @ScaledMetric(relativeTo: .body) private var tapTarget: CGFloat = 44

    init(
        session: RecordedSession,
        store: RecordedSessionStore,
        controller: SessionRecorderController,
        openAt: TimeInterval? = nil
    ) {
        self.openAt = openAt
        self.initialSession = session
        self.store = store
        self.controller = controller
        _playback = StateObject(
            wrappedValue: RecordingPlaybackController(audioURL: store.audioURL(for: session), startAt: openAt ?? 0)
        )
    }

    private var session: RecordedSession {
        store.sessions.first(where: { $0.id == initialSession.id }) ?? initialSession
    }

    private var canTranscribe: Bool { session.state != .transcribing }

    /// The download that would let this recording be transcribed on the phone, where there is one.
    private var missingLanguageModel: TinyASRModelBundle? {
        guard canTranscribe, session.state != .done,
              let bundle = TinyASRModelBundle.bundle(for: SpeechLocaleResolver.current),
              !TinyASRModelStore(bundle: bundle).isModelPresent else { return nil }
        return bundle
    }

    private struct NumberedLine: Identifiable {
        let id: Int
        let line: RecordedLine
    }

    private var numberedLines: [NumberedLine] {
        (session.lines ?? []).enumerated().map { NumberedLine(id: $0.offset, line: $0.element) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            details
                .task {
                    guard let openAt, let line = RecordedLine.index(at: openAt, in: session.lines ?? []) else { return }
                    // The rows have to be laid out before one can be scrolled to.
                    try? await Task.sleep(for: .milliseconds(100))
                    proxy.scrollTo(line, anchor: .center)
                }
        }
    }

    private var details: some View {
        List {
            Section("Recording") {
                LabeledContent("Date") {
                    Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent("Duration") {
                    Text(RecordingTimeFormatter.string(from: session.duration))
                }

                HStack(spacing: 12) {
                    Button {
                        playback.togglePlayback()
                    } label: {
                        Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title)
                            .frame(minWidth: tapTarget, minHeight: tapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(playback.isPlaying ? "Pause recording" : "Play recording")

                    Text(RecordingTimeFormatter.playbackTime(
                        elapsed: playback.elapsed,
                        duration: playback.duration
                    ))
                    .font(.system(.body, design: .monospaced))

                    Spacer()

                    ShareLink(item: store.audioURL(for: session)) {
                        Label("Share Audio", systemImage: "square.and.arrow.up")
                    }
                }

                if let failureReason = playback.failureReason {
                    Text(failureReason)
                        .font(.footnote)
                        .foregroundStyle(OGTheme.errorLabel)
                }
            }

            Section {
                HStack {
                    Text("Status")
                    Spacer()
                    TranscriptionStateBadge(state: session.state)
                }

                if let failureReason = session.failureReason, !failureReason.isEmpty {
                    Text(failureReason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No transcript available.")
                        .foregroundStyle(.secondary)
                } else {
                    let lines = numberedLines
                    if lines.isEmpty {
                        Text(session.transcript)
                            .textSelection(.enabled)
                    } else {
                        let current = playback.elapsed > 0
                            ? RecordedLine.index(at: playback.elapsed, in: session.lines ?? []) : nil
                        ForEach(lines) { numbered in
                            RecordedLineRow(line: numbered.line, isCurrent: numbered.id == current) {
                                playback.play(from: numbered.line.start)
                            }
                        }
                    }
                    ShareLink(item: session.transcript) {
                        Label("Share Transcript", systemImage: "square.and.arrow.up")
                    }
                }

                if let bundle = missingLanguageModel {
                    RecordingLanguageModelRow(bundle: bundle) { controller.transcribeAgain(session) }
                }

                if canTranscribe {
                    Button {
                        controller.transcribeAgain(session)
                    } label: {
                        if session.state == .pending {
                            Label("Transcribe", systemImage: "text.bubble")
                        } else {
                            Label("Transcribe Again", systemImage: "arrow.clockwise")
                        }
                    }
                }
            } header: {
                Text("Transcript")
            }
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onDisappear {
            playback.pause()
        }
    }
}

/// A line of the transcript. Tapping it plays the recording from there.
private struct RecordedLineRow: View {
    let line: RecordedLine
    /// The line at the playback position.
    let isCurrent: Bool
    let play: () -> Void

    @Environment(\.appAccent) private var accent

    var body: some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 2) {
                Text(RecordingTimeFormatter.string(for: line))
                    .font(.caption.monospacedDigit().weight(isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? accent : .secondary)
                Text(line.labelledText)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: OGMetrics.minTouchTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                UIPasteboard.general.string = line.labelledText
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
        // What was said first, then when: the time is the lesser part of it.
        .accessibilityLabel(line.labelledText)
        .accessibilityValue(RecordingTimeFormatter.spoken(for: line))
        .accessibilityHint("Plays the recording from here.")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

private struct TranscriptionStateBadge: View {
    let state: TranscriptionState

    var body: some View {
        HStack(spacing: 4) {
            if state == .transcribing {
                ProgressView()
                    .controlSize(.mini)
            }
            Text(state.displayName)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(state.labelTint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(state.tint.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Transcript \(state.displayName)")
    }
}

private extension TranscriptionState {
    var displayName: String {
        switch self {
        case .pending: return String(localized: "Not transcribed")
        case .transcribing: return String(localized: "Transcribing")
        case .done: return String(localized: "Done")
        case .failed: return String(localized: "Failed")
        case .unavailable: return String(localized: "Unavailable")
        }
    }

    /// Badge fill wash — the uncorrected status hue.
    var tint: Color {
        switch self {
        case .pending: return OGTheme.warn
        case .transcribing: return .blue
        case .done: return OGTheme.ok
        case .failed: return OGTheme.error
        case .unavailable: return .secondary
        }
    }

    /// Badge text colour — the WCAG-AA-audited label variant.
    var labelTint: Color {
        switch self {
        case .pending: return OGTheme.warnLabel
        case .transcribing: return .blue
        case .done: return OGTheme.okLabel
        case .failed: return OGTheme.errorLabel
        case .unavailable: return .secondary
        }
    }
}

@MainActor
private final class RecordingPlaybackController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var failureReason: String?

    private var player: AVAudioPlayer?
    private var progressTimer: Timer?

    init(audioURL: URL, startAt: TimeInterval = 0) {
        super.init()
        do {
            let player = try AVAudioPlayer(contentsOf: audioURL)
            self.player = player
            self.duration = player.duration
            player.delegate = self
            player.prepareToPlay()
            seek(to: startAt)
        } catch {
            failureReason = String(localized: "The audio file could not be opened: \(error.localizedDescription)")
        }
    }

    deinit {
        progressTimer?.invalidate()
    }

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopProgressTimer()
        updateElapsed()
    }

    func play(from time: TimeInterval) {
        seek(to: time)
        play()
    }

    /// Move to `time`, short of the very end: playing from the end starts again from the beginning.
    private func seek(to time: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(0, time), max(0, player.duration - 0.1))
        updateElapsed()
    }

    private func play() {
        guard let player else { return }
        if player.currentTime >= player.duration {
            player.currentTime = 0
        }
        guard player.play() else {
            failureReason = String(localized: "The audio file could not be played.")
            return
        }
        isPlaying = true
        failureReason = nil
        startProgressTimer()
    }

    private func startProgressTimer() {
        stopProgressTimer()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateElapsed()
            }
        }
    }

    private func stopProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func updateElapsed() {
        elapsed = player?.currentTime ?? 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.stopProgressTimer()
            self.updateElapsed()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let reason = error?.localizedDescription ?? String(localized: "Unknown playback error")
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.stopProgressTimer()
            self.failureReason = String(localized: "The audio file could not be played: \(reason)")
        }
    }
}
