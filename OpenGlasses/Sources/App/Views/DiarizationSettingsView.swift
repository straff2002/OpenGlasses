import SwiftUI

/// Settings for speaker diarization ("who said what"). Off by default — it sends audio to
/// Deepgram's cloud, so it requires an explicit opt-in + key and is unavailable under HIPAA mode.
/// Speakers are named on the captions themselves; a name is never saved, so none are listed here.
struct DiarizationSettingsView: View {
    @State private var enabled = Config.diarizationEnabled
    @State private var keyInput = Config.deepgramAPIKey
    @State private var model = Config.diarizationModel

    private let models = ["nova-3", "nova-2", "nova-2-meeting"]

    var body: some View {
        Form {
            if Config.hipaaMode {
                Section {
                    Label("Disabled in HIPAA mode", systemImage: "lock.shield")
                        .foregroundStyle(.secondary)
                } footer: {
                    Text("Cloud diarization is hard-disabled while HIPAA mode is on, so clinical audio never leaves the device.")
                }
            }

            Section {
                Toggle("Enable Diarization", isOn: $enabled)
                    .disabled(Config.hipaaMode)
                    .onChange(of: enabled) { _, newValue in
                        Config.diarizationEnabled = newValue
                        CloudSharingReview.shared.run()
                    }
            } footer: {
                Text("Labels each caption and meeting line with the speaker. When off, transcription works exactly as today (a single, unlabeled stream).")
            }

            Section {
                SecretInputField(placeholder: String(localized: "Deepgram API Key"), text: $keyInput)
                    .onChange(of: keyInput) { _, newValue in
                        Config.setDeepgramAPIKey(newValue.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                if keyInput.isEmpty {
                    Link(destination: URL(string: "https://console.deepgram.com/")!) {
                        HStack {
                            Label("Get API Key", systemImage: "arrow.up.forward.square")
                            Spacer()
                            Text("deepgram.com").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Deepgram")
            } footer: {
                Text("""
                Raw audio is streamed to Deepgram's cloud for transcription — including the voices \
                of anyone nearby, not just you. Many places (two-party-consent jurisdictions) \
                require everyone's consent before their speech is recorded, and Deepgram may retain \
                or use audio under its own terms. Unlike the on-device visual bystander filter, \
                there is no audio equivalent — nearby speech is sent as captured. The key is stored \
                in the Keychain; only enable this where recording bystanders is lawful and \
                acceptable.
                """)
            }

            Section {
                Picker("Model", selection: $model) {
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
                .onChange(of: model) { _, newValue in
                    Config.diarizationModel = newValue
                }
            } header: {
                Text("Model")
            } footer: {
                Text("nova-3 has the strongest diarization. Streaming is billed per minute of audio.")
            }
        }
        .navigationTitle("Diarization")
        .ogFormStyle()
    }
}
