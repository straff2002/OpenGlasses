import SwiftUI
import Translation

/// Choose the language people nearby are speaking, and download it (Plan OH). Used by the
/// Translation settings and by a tour and its stops, which keep their own choice.
struct SpokenLanguagesView: View {
    @Binding var selection: String?
    /// The row that chooses no language, and what it says it does.
    let noneTitle: String
    let noneDetail: String
    /// The language captions are written in, for Apple's translation download.
    var target = Config.translationTargetLanguage

    @ObservedObject private var store = SpokenLanguageStore.shared
    @State private var query = ""
    /// Set once a speech model has arrived, to ask the system for the matching translation.
    @State private var translationPair: TranslationSession.Configuration?

    private var found: [SpokenLanguage] { SpokenLanguageCatalog.search(query, in: store.languages) }

    var body: some View {
        Form {
            SearchHelpLine("Search languages", query: query)
            if query.isEmpty {
                Section {
                    OGSelectionRow(title: noneTitle, isSelected: selection == nil,
                                   accessibilityText: "\(noneTitle), \(noneDetail)") { choose(nil) }
                } footer: {
                    // Not the row's subtitle, which stops at two lines.
                    Text(noneDetail).accessibilityHidden(true)
                }
            }
            if let failure = store.failure {
                Section { OGStatusLabel(failure, kind: .error) }
            }
            let ready = found.filter(\.isInstalled)
            if !ready.isEmpty {
                Section("On this phone") { ForEach(ready) { row($0) } }
            }
            let rest = found.filter { !$0.isInstalled }
            if !rest.isEmpty {
                Section {
                    ForEach(rest) { row($0) }
                } header: {
                    Text("Available to download")
                } footer: {
                    Text("Apple supplies these languages. Once one is downloaded, your phone can hear it and translate it with no connection.")
                }
            }
            if store.loaded, found.isEmpty {
                Section {
                    Text(query.isEmpty ? "No languages are available on this phone." : "No language matches your search.")
                        .foregroundStyle(.secondary)
                }
            } else if !store.loaded {
                Section { ProgressView("Looking for languages…") }
            }
        }
        // Always in view: the list is long and the language wanted is rarely near the top.
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle("Language to Listen For")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .task { await store.refresh() }
        // The system shows its own sheet for a translation that isn't on the phone yet.
        .translationTask(translationPair) { session in
            try? await session.prepareTranslation()
        }
    }

    @ViewBuilder
    private func row(_ language: SpokenLanguage) -> some View {
        let native = language.nativeName == language.name ? nil : language.nativeName
        switch language.state {
        case .installed:
            OGSelectionRow(title: language.name, subtitle: native, isSelected: selection == language.id,
                           accessibilityText: language.name) { choose(language.id) }
                .swipeActions(edge: .trailing) {
                    Button("Remove", role: .destructive) {
                        if selection == language.id { choose(nil) }
                        Task { await store.remove(language.id) }
                    }
                }
        case .available, .downloading:
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.name)
                    if let native { Text(native).font(.footnote).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .combine)
                Spacer()
                if let progress = store.progress[language.id] {
                    ProgressView(value: progress).frame(width: 72)
                        .accessibilityLabel("Downloading \(language.name)")
                } else {
                    Button("Download") { download(language) }
                        .buttonStyle(.ogProminentCompact)
                        .accessibilityLabel("Download \(language.name)")
                }
            }
        }
    }

    private func choose(_ id: String?) {
        selection = id
        guard let id, !SpokenLanguageCatalog.sameLanguage(id, target) else { return }
        // Asks only when the pair is missing; it is quick and silent when it is here.
        translationPair = .init(source: Locale.Language(identifier: id), target: Locale.Language(identifier: target))
    }

    private func download(_ language: SpokenLanguage) {
        Task { if await store.download(language.id) { choose(language.id) } }
    }
}

/// On a tour in use whose language isn't on this phone: says so and downloads it. Someone who was
/// sent a tour meets it here, because they never chose the language.
struct TourLanguageDownloadRow: View {
    let language: String
    @ObservedObject private var store = SpokenLanguageStore.shared
    @State private var translationPair: TranslationSession.Configuration?

    private var name: String { SpokenLanguageCatalog.shortName(language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Download \(name) to translate captions here, with no connection.")
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let progress = store.progress[language] {
                    ProgressView(value: progress).frame(width: 72)
                        .accessibilityLabel("Downloading \(name)")
                } else {
                    Button("Download") { download() }
                        .buttonStyle(.ogProminentCompact)
                        .accessibilityLabel("Download \(name)")
                }
            }
            if let failure = store.failure { OGStatusLabel(failure, kind: .error) }
        }
        .translationTask(translationPair) { session in
            try? await session.prepareTranslation()
        }
    }

    private func download() {
        let target = Config.translationTargetLanguage
        Task {
            guard await store.download(language), !SpokenLanguageCatalog.sameLanguage(language, target) else { return }
            translationPair = .init(source: Locale.Language(identifier: language),
                                    target: Locale.Language(identifier: target))
        }
    }
}

/// The row that opens the list, for a setting, a tour or a stop.
struct SpokenLanguageLink: View {
    let title: LocalizedStringKey
    @Binding var selection: String?
    let noneTitle: String
    let noneDetail: String

    var body: some View {
        NavigationLink {
            SpokenLanguagesView(selection: $selection, noneTitle: noneTitle, noneDetail: noneDetail)
        } label: {
            LabeledContent(title, value: selection.map { SpokenLanguageCatalog.name($0) } ?? noneTitle)
        }
    }
}
