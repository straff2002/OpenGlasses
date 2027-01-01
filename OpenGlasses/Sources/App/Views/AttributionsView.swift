import SwiftUI

/// Third-party model, library and data attributions, linked from Settings › About. Each entry
/// names the component, its role in the app, and its licence; adding a row here is part
/// of shipping any new bundled or downloaded model (the CK plan's About-attribution
/// requirement established the pattern).
@MainActor
struct AttributionsView: View {

    private struct Attribution: Identifiable {
        let id = UUID()
        let name: String
        let role: String
        let license: String
    }

    private let models: [Attribution] = [
        Attribution(
            name: String(localized: "Fingerspelling recognition model"),
            role: String(localized: "On-device ASL fingerspelling recognition. Trained on the Google ASL Fingerspelling corpus by Google and the Deaf Professional Arts Network."),
            license: String(localized: "Model Apache 2.0 · corpus CC BY 4.0")),
        Attribution(
            name: "MediaPipe holistic landmarker",
            role: String(localized: "Hand, pose, and face landmark extraction feeding the fingerspelling recognizer (Google MediaPipe)."),
            license: "Apache 2.0"),
        Attribution(
            name: "Kokoro TTS",
            role: String(localized: "On-device neural text-to-speech voice tier."),
            license: "Apache 2.0"),
        Attribution(
            name: "NeuTTS Mini 1",
            role: String(localized: "On-device neural text-to-speech voice tier. Copyright 2025-2026 Neuphonic Limited; includes parts of Qwen3-TTS (Apache 2.0). The licence is installed with the model."),
            license: "NeuTTS Open License 1.1"),
        Attribution(
            name: String(localized: "NeuTTS voices"),
            role: String(localized: "Made from recordings in FLEURS (Google) and the VCTK Corpus (University of Edinburgh), encoded by the model."),
            license: "CC BY 4.0"),
        Attribution(
            name: "SenseVoice ASR",
            role: String(localized: "On-device speech recognition tier."),
            license: "Apache 2.0"),
        Attribution(
            name: "TinyASR",
            role: String(localized: "On-device transcription of recordings, downloaded for the languages you choose. Each download includes Silero VAD (MIT)."),
            license: "Apache 2.0"),
        Attribution(
            name: "Silero VAD",
            role: String(localized: "On-device voice activity detection that notices when you stop talking. Bundled with the app as a Core ML conversion, published under MIT. Copyright (c) 2020-present Silero Team."),
            license: "MIT"),
    ]

    private let libraries: [Attribution] = [
        Attribution(
            name: "MediaPipe Tasks",
            role: String(localized: "Vision task runtime for the landmark pipeline (Google)."),
            license: "Apache 2.0"),
        Attribution(
            name: "sherpa-onnx",
            role: String(localized: "On-device speech runtime behind the Kokoro and SenseVoice tiers (k2-fsa)."),
            license: "Apache 2.0"),
        Attribution(
            name: "NeuTTS",
            role: String(localized: "Engine behind the NeuTTS voices, built without usage reporting. Includes ggml, ICU and others; their notices are inside the app."),
            license: "NeuTTS Open License 1.1"),
        Attribution(
            name: String(localized: "TinyASR engine"),
            role: String(localized: "Runs the TinyASR models on your iPhone."),
            license: "Apache 2.0"),
        Attribution(
            name: "ONNX Runtime",
            role: String(localized: "Inference engine backing sherpa-onnx (Microsoft)."),
            license: "MIT"),
    ] + (RokidSession.included ? AttributionsView.rokidLibraries : [])

    /// Listed only in a build that contains them (glasses builds for a real iPhone).
    private static let rokidLibraries: [Attribution] = [
        Attribution(
            name: "Rokid CXR-L SDK",
            role: String(localized: "Connects Rokid glasses through the Hi Rokid app. Copyright Rokid."),
            license: String(localized: "Rokid's own terms")),
        Attribution(
            name: "CocoaLumberjack",
            role: String(localized: "Logging library used by the Rokid SDK. Copyright (c) 2010-2026, Deusty, LLC."),
            license: "BSD 3-Clause"),
    ]

    /// Data generated offline from an open library and bundled — not linked code. The version
    /// matches every bundled table's `libraryVersion` (SaturationTableNoticeTests).
    private let referenceData: [Attribution] = [
        Attribution(
            name: "CoolProp 8.0.0",
            role: String(localized: "Refrigerant saturation (pressure–temperature) tables, generated offline. Copyright (c) 2012-2018 Ian H. Bell and other CoolProp developers."),
            license: "MIT"),
        Attribution(
            name: String(localized: "Conductor reference data"),
            role: String(localized: "Standard AWG conductor areas and conductor resistivity figures at 75 °C, for voltage drop: copper and aluminium factors in Ω·cmil/ft and Ω·mm²/m, the metric ones worked from the IEC 60028 and IEC 60889 resistivities."),
            license: String(localized: "Standard engineering figures")),
        Attribution(
            name: "OurAirports",
            role: String(localized: "Airport codes, names, cities and countries for reading flight bookings, with time zones from the IANA time zone database."),
            license: String(localized: "Public domain")),
    ]

    var body: some View {
        OGScrollPage {
            OGSection(
                header: "Models",
                footer: "Downloaded models run entirely on this device; camera frames and audio never leave it for these features."
            ) {
                rows(models)
            }

            OGSection(header: "Libraries") {
                rows(libraries)
            }

            OGSection(header: "Reference data") {
                rows(referenceData)
            }
        }
        .navigationTitle("Attributions")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func rows(_ attributions: [Attribution]) -> some View {
        ForEach(Array(attributions.enumerated()), id: \.element.id) { index, entry in
            if index > 0 { OGDivider() }
            OGRow(entry.name, subtitle: entry.role, showsChevron: false) {
                Text(entry.license)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120, alignment: .trailing)
            }
        }
    }
}

#Preview {
    NavigationStack {
        AttributionsView()
    }
}
