import SwiftUI

/// The download that lets recordings in a language be transcribed on the phone (Plan PX). Used in
/// Settings, where it can be removed too, and under a recording that needs it.
struct RecordingLanguageModelRow: View {
    let bundle: TinyASRModelBundle
    var canRemove = false
    /// Called when the download has finished and the model is ready.
    var onReady: () -> Void = {}

    @ObservedObject private var downloader: TinyASRModelDownloader

    init(bundle: TinyASRModelBundle, canRemove: Bool = false, onReady: @escaping () -> Void = {}) {
        self.bundle = bundle
        self.canRemove = canRemove
        self.onReady = onReady
        self.downloader = TinyASRDownloads.downloader(for: bundle)
    }

    /// The models worth a row in Settings: the one for this language, and any already downloaded, so
    /// that it can be removed after the language has changed.
    static func bundlesForSettings(locale: Locale, isInstalled: (TinyASRModelBundle) -> Bool = {
        TinyASRModelStore(bundle: $0).isModelPresent
    }) -> [TinyASRModelBundle] {
        let current = TinyASRModelBundle.bundle(for: locale)
        return TinyASRModelBundle.all.filter { $0.id == current?.id || isInstalled($0) }
    }

    var body: some View {
        switch downloader.state {
        case .ready:
            if canRemove {
                LabeledContent("Recordings in \(bundle.displayName)", value: String(localized: "Installed"))
                Button("Remove \(bundle.displayName)", role: .destructive) { downloader.deleteModel() }
            }
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloading… \(Int(progress * 100))%")
                ProgressView(value: progress)
            }
        case .verifying:
            HStack {
                Text("Verifying…")
                Spacer()
                ProgressView()
            }
        case .failed(let reason):
            Text(reason).font(.caption).foregroundStyle(OGTheme.errorLabel)
            downloadButton
        case .notDownloaded:
            downloadButton
        }
    }

    private var downloadButton: some View {
        Button {
            Task {
                await downloader.download()
                if downloader.state == .ready { onReady() }
            }
        } label: {
            if canRemove {
                Label("Recordings in \(bundle.displayName) (\(size))", systemImage: "arrow.down.circle")
            } else {
                Label("Download \(bundle.displayName) (\(size))", systemImage: "arrow.down.circle")
            }
        }
    }

    private var size: String {
        bundle.approxDownloadBytes.formatted(.byteCount(style: .file))
    }
}
