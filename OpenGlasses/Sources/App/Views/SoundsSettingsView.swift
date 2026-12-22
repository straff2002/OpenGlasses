import SwiftUI

/// Voice & Triggers › Sounds (Plan OO): a set for every moment of a conversation, a choice for each
/// moment, and the sounds that never change.
struct SoundsSettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var store = SoundStore.shared
    // Seeded from Config and written straight back. Shown in Simple Mode too: it is the one way to
    // silence the working sound.
    @State private var thinkingSoundEnabled = Config.thinkingSoundEnabled
    @State private var soundsTheSame = false
    @State private var confirmsReset = false
    @State private var failed = false
    @State private var demo: Task<Void, Never>?

    private var speech: TextToSpeechService { appState.speechService }

    var body: some View {
        Form {
            sets
            moments
            thinking
            fixed
            if !store.profile.isStandard { reset }
        }
        .navigationTitle("Sounds")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear { store.loadIfNeeded() }
        .onDisappear { demo?.cancel() }
        .task(id: store.profile) { soundsTheSame = store.listeningSoundsLikeHeard() }
        .alert("Your choice couldn't be saved. Try again.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: - Sets

    private var sets: some View {
        Section {
            ForEach(SoundSet.allCases) { set in
                SoundChoiceRow(title: set.title, detail: set.explanation,
                               isSelected: store.profile.soundSet == set,
                               choose: { failed = !store.use(set) },
                               play: { play(set) })
            }
        } header: {
            Text("Set")
        } footer: {
            Text("A set changes every sound below at once. A moment with your own sound keeps it, and one you turned off stays off.")
        }
    }

    /// The set's listening, heard and ended sounds, one after another.
    private func play(_ set: SoundSet) {
        demo?.cancel()
        demo = Task {
            for moment in [ConversationSound.listening, .heard, .ended] {
                speech.preview(speech.conversationSounds.playback(of: set, for: moment), for: moment)
                try? await Task.sleep(nanoseconds: 800_000_000)
                if Task.isCancelled { return }
            }
        }
    }

    // MARK: - Moments

    private var moments: some View {
        Section {
            ForEach(ConversationSound.allCases) { moment in
                HStack(spacing: OGMetrics.rowSpacing) {
                    NavigationLink {
                        MomentSoundView(appState: appState, moment: moment)
                    } label: {
                        MomentSoundLabel(moment: moment, profile: store.profile, thinkingSoundOn: thinkingSoundEnabled)
                    }
                    if isHeard(moment) {
                        SoundPlayButton(name: moment.title) {
                            demo?.cancel()
                            speech.preview(speech.conversationSounds.playback(for: moment), for: moment)
                        }
                    }
                }
            }
            if soundsTheSame {
                Text("Listening and Heard You sound the same, so you can't tell them apart by ear.")
                    .font(.footnote)
                    .foregroundStyle(OGTheme.warnLabel)
            }
        } header: {
            Text("Sounds")
        } footer: {
            Text("Choose a different sound for one moment, use a sound file, or record your own.")
        }
    }

    private func isHeard(_ moment: ConversationSound) -> Bool {
        ConversationSoundResolver.pick(for: moment, profile: store.profile, thinkingSoundOn: thinkingSoundEnabled,
                                       callLink: false) != .silent
    }

    private var thinking: some View {
        Section {
            InfoToggle(
                title: "Thinking Sound",
                isOn: Binding(
                    get: { thinkingSoundEnabled },
                    set: { newValue in
                        thinkingSoundEnabled = newValue
                        Config.thinkingSoundEnabled = newValue
                    }
                ),
                info: "A soft sound that repeats while the assistant works on your request. Over call-quality Bluetooth audio it plays higher, so the link can carry it. Turn it off for silence; with VoiceOver on, you hear \"Thinking\" instead."
            )
        } footer: {
            Text("Turns the Working sound on or off.")
        }
    }

    // MARK: - Sounds that don't change

    private var fixed: some View {
        Section {
            ForEach(FixedSound.allCases.filter { !$0.needsGlasses || GlassesSupportPolicy.isSupported }) { sound in
                Button {
                    demo?.cancel()
                    speech.preview(sound)
                } label: {
                    HStack {
                        Text(sound.title).foregroundStyle(Color(.label))
                        Spacer(minLength: 8)
                        Image(systemName: "play.circle").font(.title3).accessibilityHidden(true)
                    }
                    .frame(minHeight: OGMetrics.minTouchTarget)
                    .contentShape(.rect)
                }
                .accessibilityHint("Plays the sound.")
            }
        } header: {
            Text("Always the Same")
        } footer: {
            if GlassesSupportPolicy.isSupported {
                Text("These sounds tell you what has happened, so they never change. The glasses' tap sounds stay the same too.")
            } else {
                Text("These sounds tell you what has happened, so they never change.")
            }
        }
    }

    private var reset: some View {
        Section {
            Button("Reset All Sounds", role: .destructive) { confirmsReset = true }
                .confirmationDialog("Go back to the standard sounds?", isPresented: $confirmsReset, titleVisibility: .visible) {
                    Button("Reset", role: .destructive) { store.deleteAll() }
                } message: {
                    Text("Every sound you added is deleted from Avenkin. Your own files are not touched.")
                }
        } footer: {
            Text("Your sounds stay on this phone and in its backup. They are never sent to an AI model.")
        }
    }
}

/// A moment in the list: what it is, what it plays, and what to know about that sound.
private struct MomentSoundLabel: View {
    let moment: ConversationSound
    let profile: SoundProfile
    let thinkingSoundOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(moment.title)
            Text(playing).font(.caption).foregroundStyle(OGTheme.secondaryLabel)
            if profile.choice(for: moment) == .own, let own = profile.ownSound(for: moment), !own.carriesOverCallLink {
                LowNotesWarning(brief: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var playing: String {
        if moment == .working, !thinkingSoundOn { return String(localized: "Off") }
        switch profile.choice(for: moment) {
        case .own?: return String(localized: "Your sound")
        case .off?: return String(localized: "Off")
        case let choice?: return choice.set?.title ?? profile.soundSet.title
        case nil: return moment.soundsByDefault ? profile.soundSet.title : String(localized: "Off")
        }
    }
}

/// A sound a call-quality link would mostly lose (`SoundBand`).
struct LowNotesWarning: View {
    var brief = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if GlassesSupportPolicy.isSupported {
                Text("Mostly low notes: you may not hear this on glasses.")
            } else {
                Text("Mostly low notes: you may not hear this over a Bluetooth call.")
            }
            if !brief { Text("When the audio is call quality, the set's sound plays instead.") }
        }
        .font(brief ? .caption : .footnote)
        .foregroundStyle(OGTheme.warnLabel)
    }
}

/// One sound to choose, with a play button beside it. Two buttons, so that hearing a sound doesn't
/// choose it.
struct SoundChoiceRow: View {
    let title: String
    var detail: String?
    let isSelected: Bool
    let choose: () -> Void
    var play: (() -> Void)?

    var body: some View {
        HStack(spacing: OGMetrics.rowSpacing) {
            Button(action: choose) {
                HStack(spacing: OGMetrics.rowSpacing) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).foregroundStyle(Color(.label))
                        if let detail {
                            Text(detail).font(.caption).foregroundStyle(OGTheme.secondaryLabel)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: OGMetrics.minTouchTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if let play { SoundPlayButton(name: title, play: play) }
        }
    }
}

struct SoundPlayButton: View {
    let name: String
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            Image(systemName: "play.circle")
                .font(.title3)
                .frame(minWidth: OGMetrics.minTouchTarget, minHeight: OGMetrics.minTouchTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Play \(name)")
    }
}
