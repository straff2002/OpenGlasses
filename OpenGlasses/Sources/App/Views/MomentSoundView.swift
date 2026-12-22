import SwiftUI
import UniformTypeIdentifiers

/// Sounds › one moment (Plan OO): follow the set, take another set's sound, turn it off, or use a
/// sound of the wearer's own from Files or the microphone.
struct MomentSoundView: View {
    @ObservedObject var appState: AppState
    let moment: ConversationSound
    @ObservedObject private var store = SoundStore.shared
    @StateObject private var recorder = SoundRecorder()
    @State private var picking = false
    @State private var opening = false
    @State private var draft: SoundDraft?
    @State private var message: String?
    @State private var confirmsRemoval = false
    @Environment(\.scenePhase) private var scenePhase

    private var speech: TextToSpeechService { appState.speechService }
    private var choice: SoundChoice? { store.profile.choice(for: moment) }
    private var own: OwnSound? { store.profile.ownSound(for: moment) }

    var body: some View {
        Form {
            choices
            yourSound
        }
        .navigationTitle(moment.title)
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): open(url)
            case .failure: message = String(localized: "That file couldn't be opened.")
            }
        }
        .sheet(item: $draft) { draft in
            SoundTrimView(moment: moment, sound: draft.sound, speech: speech) { prepared in
                guard store.add(prepared, for: moment) else {
                    message = String(localized: "Your sound couldn't be saved. Try again.")
                    return
                }
                message = nil
            }
        }
        .onChange(of: recorder.recorded) { _, recorded in
            guard let recorded else { return }
            recorder.recorded = nil
            draft = SoundDraft(sound: recorded)
        }
        // A conversation needs the microphone more than a sound does.
        .onChange(of: appState.isListening) { _, listening in if listening { recorder.cancel() } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { recorder.cancel() } }
        .onDisappear { recorder.cancel() }
    }

    // MARK: - Built in

    private var choices: some View {
        Section {
            if moment.soundsByDefault {
                SoundChoiceRow(title: String(localized: "Same as the Set"), detail: store.profile.soundSet.title,
                               isSelected: choice == nil, choose: { choose(nil) },
                               play: { preview(store.profile.soundSet) })
            }
            // Working has its own switch, Thinking Sound, on the screen before.
            if moment != .working {
                SoundChoiceRow(title: String(localized: "Off"),
                               isSelected: choice == .off || (choice == nil && !moment.soundsByDefault),
                               choose: { choose(moment.soundsByDefault ? .off : nil) })
            }
            ForEach(SoundSet.allCases) { set in
                SoundChoiceRow(title: set.title, isSelected: choice == SoundChoice(set),
                               choose: { choose(SoundChoice(set)) }, play: { preview(set) })
            }
            if let own {
                SoundChoiceRow(title: String(localized: "Your Sound"), detail: length(own),
                               isSelected: choice == .own, choose: { choose(.own) },
                               play: { play(own) })
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(moment.explanation)
                if moment == .answer { Text("Your answer starts after the sound has played.") }
                if moment == .working, !Config.thinkingSoundEnabled {
                    Text("Thinking Sound is off, so nothing plays while the assistant works.")
                }
            }
        }
    }

    private func choose(_ choice: SoundChoice?) {
        message = store.choose(choice, for: moment) ? nil : String(localized: "Your choice couldn't be saved. Try again.")
    }

    private func preview(_ set: SoundSet) {
        speech.preview(speech.conversationSounds.playback(of: set, for: moment), for: moment)
    }

    private func play(_ own: OwnSound) {
        guard let clip = speech.conversationSounds.clip(of: own, for: moment) else {
            message = String(localized: "Your sound couldn't be read, so the set's sound plays instead.")
            return
        }
        speech.preview(.clip(clip), for: moment)
    }

    private func length(_ own: OwnSound) -> String {
        String(localized: "\(own.seconds.formatted(.number.precision(.fractionLength(1)))) seconds")
    }

    // MARK: - The wearer's own

    private var yourSound: some View {
        Section {
            if recorder.isActive {
                recording
            } else {
                Button { message = nil; picking = true } label: {
                    WrappingRowLabel(title: "Choose from Files", systemImage: "folder")
                }
                .disabled(opening)
                Button(action: record) { WrappingRowLabel(title: "Record a Sound", systemImage: "mic") }
                    .disabled(opening)
                if own != nil {
                    Button("Delete Your Sound", role: .destructive) { confirmsRemoval = true }
                        .confirmationDialog("Delete your sound?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                message = store.removeOwn(for: moment) ? nil
                                    : String(localized: "Your sound couldn't be deleted. Try again.")
                            }
                        }
                }
            }
            if opening { ProgressView("Opening your sound") }
            if let own, !own.carriesOverCallLink { LowNotesWarning() }
            if let message { Text(message).foregroundStyle(OGTheme.errorLabel) }
            if case .refused(let refusal) = recorder.phase {
                Text(refusal.message).foregroundStyle(OGTheme.errorLabel)
            }
        } header: {
            Text("Your Sound")
        } footer: {
            Text("Up to \(moment.longest.formatted(.number)) seconds. If yours is longer, you choose which part to keep.")
        }
    }

    private var recording: some View {
        HStack(spacing: OGMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recorder.phase == .starting ? "Starting the microphone" : "Recording")
                Text("\(recorder.seconds.formatted(.number.precision(.fractionLength(1)))) seconds")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(OGTheme.secondaryLabel)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button("Stop", systemImage: "stop.circle.fill") { recorder.finish() }
                .buttonStyle(.borderless)
                .frame(minHeight: OGMetrics.minTouchTarget)
        }
    }

    private func record() {
        message = nil
        speech.stopSpeaking()
        recorder.start(from: appState.captureAudioRouter, muted: appState.micMuted) { [weak appState] in
            guard let appState else { return true }
            return appState.inConversation || appState.isListening
                || (appState.currentMode.isRealtime && appState.isSessionActive(appState.currentMode))
        }
    }

    private func open(_ url: URL) {
        message = nil
        opening = true
        Task {
            let decoded = await Task.detached { () -> SoundDecoder.Decoded? in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return try? SoundDecoder.decode(url)
            }.value
            opening = false
            if let decoded {
                draft = SoundDraft(sound: decoded)
            } else {
                message = String(localized: "That file couldn't be read. Try a different sound.")
            }
        }
    }
}

private struct SoundDraft: Identifiable {
    let id = UUID()
    let sound: SoundDecoder.Decoded
}

/// The part of a sound to keep, chosen on its waveform.
private struct SoundTrimView: View {
    let moment: ConversationSound
    let sound: SoundDecoder.Decoded
    let speech: TextToSpeechService
    let use: (SoundPreparation.Prepared) -> Void

    @State private var start: TimeInterval
    @State private var bars: [Float] = []
    @State private var prepared: SoundPreparation.Prepared?
    @State private var refused = false
    @Environment(\.dismiss) private var dismiss

    init(moment: ConversationSound, sound: SoundDecoder.Decoded, speech: TextToSpeechService,
         use: @escaping (SoundPreparation.Prepared) -> Void) {
        self.moment = moment
        self.sound = sound
        self.speech = speech
        self.use = use
        _start = State(initialValue: SoundPreparation.suggestedStart(sound.samples, longest: moment.longest))
    }

    /// The latest the part can begin.
    private var latest: TimeInterval { max(0, sound.seconds - moment.longest) }
    private var end: TimeInterval { min(sound.seconds, start + moment.longest) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    waveform
                    if latest > 0.05 {
                        Slider(value: $start, in: 0...latest) { Text("Start of the part to keep") }
                            .accessibilityValue(range)
                        Text(range).monospacedDigit().foregroundStyle(OGTheme.secondaryLabel).accessibilityHidden(true)
                    }
                    Button {
                        if let prepared { speech.preview(.clip(ConversationSoundPlayer.clip(of: prepared, for: moment)), for: moment) }
                    } label: {
                        WrappingRowLabel(title: "Play", systemImage: "play.circle")
                    }
                    .disabled(prepared == nil)
                    if let prepared, prepared.bandShare < SoundBand.leastShare { LowNotesWarning() }
                    if refused {
                        Text("There is no sound in this part. Choose another.").foregroundStyle(OGTheme.errorLabel)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if latest > 0.05 {
                            Text("Up to \(moment.longest.formatted(.number)) seconds are kept. Move the slider to choose which part.")
                        }
                        if sound.truncated { Text("Only the first two minutes of this file are shown.") }
                        Text("Only this part is saved, at the same loudness as the built-in sound.")
                    }
                }
            }
            .navigationTitle(moment.title)
            .navigationBarTitleDisplayMode(.inline)
            .ogFormStyle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Sound") {
                        guard let prepared else { return }
                        use(prepared)
                        dismiss()
                    }
                    .disabled(prepared == nil)
                }
            }
        }
        .task {
            let samples = sound.samples
            bars = await Task.detached { SoundPreparation.bars(samples, count: 80) }.value
        }
        .task(id: start) { await prepare() }
    }

    private var range: String {
        let digits = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return String(localized: "\(start.formatted(digits)) to \(end.formatted(digits)) of \(sound.seconds.formatted(digits)) seconds")
    }

    private var waveform: some View {
        Canvas { context, size in
            guard !bars.isEmpty, sound.seconds > 0 else { return }
            let step = size.width / CGFloat(bars.count)
            for (index, bar) in bars.enumerated() {
                let at = (Double(index) + 0.5) / Double(bars.count) * sound.seconds
                let kept = at >= start && at <= end
                let height = max(2, size.height * CGFloat(bar))
                let rect = CGRect(x: CGFloat(index) * step + step * 0.15, y: (size.height - height) / 2,
                                  width: step * 0.7, height: height)
                let path = Path(roundedRect: rect, cornerRadius: step * 0.35)
                if kept {
                    context.fill(path, with: .style(.tint))
                } else {
                    context.fill(path, with: .color(OGTheme.secondaryLabel.opacity(0.35)))
                }
            }
        }
        .frame(height: 72)
        .accessibilityHidden(true)
    }

    /// Cut, level and measure the part, once the slider has rested.
    private func prepare() async {
        prepared = nil
        refused = false
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard !Task.isCancelled else { return }
        let (samples, start, moment) = (sound.samples, start, moment)
        let made = await Task.detached { try? SoundPreparation.prepare(samples, from: start, for: moment) }.value
        guard !Task.isCancelled else { return }
        prepared = made
        refused = made == nil
    }
}
