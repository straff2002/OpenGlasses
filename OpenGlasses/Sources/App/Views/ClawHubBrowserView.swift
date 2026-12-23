import SwiftUI
import UniformTypeIdentifiers

/// Browse, search, and install skills from ClawHub.ai — the public skill registry.
struct ClawHubBrowserView: View {
    @Environment(\.appAccent) private var accent
    @StateObject private var skillStore = InstalledSkillStore.shared
    @State private var skills: [ClawHubSkill] = []
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedSkill: ClawHubSkill?
    @State private var installingSlug: String?
    @State private var selectedSort: SkillSort = .trending
    @State private var canLoadMore = true
    @ScaledMetric(relativeTo: .subheadline) private var sortTabTapTarget: CGFloat = 44

    // Library export / import (Plan Q — gated behind agent mode).
    @State private var shareItem: ShareItem?
    @State private var importingLibrary = false
    @State private var pendingImportData: Data?
    @State private var pendingImportCount = 0
    @State private var libraryMessage: String?

    enum SkillSort: String, CaseIterable, Identifiable {
        case trending = "trending"
        case newest = "newest"
        case mostDownloaded = "most_downloaded"
        case starred = "starred"
        case recentlyUpdated = "updated"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .trending: return String(localized: "Trending")
            case .newest: return String(localized: "Newest")
            case .mostDownloaded: return String(localized: "Most Downloaded")
            case .starred: return String(localized: "Starred")
            case .recentlyUpdated: return String(localized: "Recently Updated")
            }
        }
        var icon: String {
            switch self {
            case .trending: return "flame"
            case .newest: return "sparkles"
            case .mostDownloaded: return "arrow.down.circle"
            case .starred: return "star"
            case .recentlyUpdated: return "clock.arrow.circlepath"
            }
        }
    }

    var body: some View {
        List {
            // MARK: Sort Tabs
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SkillSort.allCases) { sort in
                            Button {
                                selectedSort = sort
                                Task { await loadSkills() }
                            } label: {
                                Label(sort.label, systemImage: sort.icon)
                                    .font(.subheadline.weight(selectedSort == sort ? .semibold : .regular))
                                    .foregroundStyle(selectedSort == sort ? Color(.label) : .secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(
                                        selectedSort == sort
                                            ? Color(.tertiarySystemFill)
                                            : Color.clear,
                                        in: Capsule()
                                    )
                                    .frame(minWidth: sortTabTapTarget, minHeight: sortTabTapTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

            // MARK: Installed Skills
            if !skillStore.installedSkills.isEmpty {
                Section {
                    ForEach(skillStore.installedSkills) { skill in
                        HStack(spacing: 12) {
                            Image(systemName: compatibilityIcon(skill.compatibility))
                                .font(.title3)
                                .foregroundStyle(compatibilityColor(skill.compatibility))
                                .frame(width: 32)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(skill.name)
                                    .font(.body.weight(.medium))
                                Text(skill.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }

                            Spacer()

                            // Named, not `Toggle("")` — `.labelsHidden()` only hides
                            // the label visually, so an empty one reaches VoiceOver
                            // as an unnamed switch.
                            Toggle(skill.name, isOn: Binding(
                                get: { skill.enabled },
                                set: { skillStore.setEnabled(skill.slug, enabled: $0) }
                            ))
                            .labelsHidden()
                            .tint(accent)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                skillStore.uninstall(slug: skill.slug)
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("Installed Skills")
                } footer: {
                    Text("Enabled skills are injected into the system prompt so the AI knows how to use them.")
                }
            }

            // MARK: Browse / Search Results
            if isLoading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                            .padding(.vertical, 20)
                        Spacer()
                    }
                }
            } else if let error = errorMessage {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Retry") { Task { await loadSkills() } }
                            .font(.caption)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else if skills.isEmpty {
                Section {
                    ContentUnavailableView(
                        searchText.isEmpty ? "No Skills Available" : "No Results",
                        systemImage: searchText.isEmpty ? "square.stack.3d.up" : "magnifyingglass",
                        description: Text(searchText.isEmpty
                            ? "Could not load skills from ClawHub. Check your connection and try again."
                            : "No skills found for \"\(searchText)\".")
                    )
                    Button("Retry") { Task { await loadSkills() } }
                        .frame(maxWidth: .infinity)
                }
            } else {
                Section {
                    ForEach(skills) { skill in
                        Button {
                            selectedSkill = skill
                        } label: {
                            skillRow(skill)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(searchText.isEmpty ? selectedSort.label : String(localized: "Search Results"))
                } footer: {
                    if !skills.isEmpty {
                        Text("\(skills.count) skills from ClawHub.ai")
                    }
                }

                // Load More
                if canLoadMore && !skills.isEmpty && searchText.isEmpty {
                    Section {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            if isLoading {
                                HStack {
                                    Spacer()
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("Loading…")
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                            } else {
                                HStack {
                                    Spacer()
                                    Label("Load More", systemImage: "arrow.down.circle")
                                    Spacer()
                                }
                            }
                        }
                        .disabled(isLoading)
                    }
                }
            }
        }
        .navigationTitle("Skill Store")
        .ogFormStyle()
        .searchable(text: $searchText)
        .onSubmit(of: .search) {
            Task { await searchSkills() }
        }
        .onChange(of: searchText) { _, newValue in
            if newValue.isEmpty {
                Task { await loadSkills() }
            }
        }
        .task { await loadSkills() }
        .toolbar {
            if Config.agentModeEnabled {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            exportLibrary()
                        } label: {
                            Label("Export Library", systemImage: "square.and.arrow.up")
                        }
                        .disabled(skillStore.installedSkills.isEmpty)

                        Button {
                            importingLibrary = true
                        } label: {
                            Label("Import Library", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(item: $selectedSkill) { skill in
            SkillDetailSheet(
                skill: skill,
                skillStore: skillStore,
                installingSlug: $installingSlug
            )
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: item.items)
        }
        .fileImporter(isPresented: $importingLibrary, allowedContentTypes: [.json]) { result in
            stageImport(result)
        }
        .alert("Import skills?", isPresented: Binding(
            get: { pendingImportData != nil },
            set: { if !$0 { pendingImportData = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingImportData = nil }
            Button("Import") { commitImport() }
        } message: {
            Text(pendingImportCount == 1
                 ? "1 skill will be added **disabled**. It injects its prompt into the AI's context, so review it and enable it before use."
                 : "\(pendingImportCount) skills will be added **disabled**. Each injects its prompt into the AI's context, so review and enable them individually before use.")
        }
        .alert("Skill Library", isPresented: Binding(
            get: { libraryMessage != nil },
            set: { if !$0 { libraryMessage = nil } }
        )) {
            Button("OK") { libraryMessage = nil }
        } message: {
            Text(libraryMessage ?? "")
        }
    }

    // MARK: - Library export / import (Plan Q)

    private func exportLibrary() {
        do {
            let data = try skillStore.exportLibraryData()
            let url = try SkillsLibraryIO.writeTempFile(data, named: "clawhub-skills.json")
            shareItem = ShareItem(items: [url])
        } catch {
            libraryMessage = String(localized: "Export failed: \(error.localizedDescription)")
        }
    }

    private func stageImport(_ result: Swift.Result<URL, Error>) {
        switch result {
        case .failure(let error):
            libraryMessage = String(localized: "Import failed: \(error.localizedDescription)")
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let preview = try skillStore.previewImport(data)
                guard !preview.isEmpty else {
                    libraryMessage = String(localized: "That file contains no skills.")
                    return
                }
                pendingImportCount = preview.count
                pendingImportData = data   // triggers the confirm alert
            } catch {
                libraryMessage = String(localized: "Couldn't read that file: \(error.localizedDescription)")
            }
        }
    }

    private func commitImport() {
        guard let data = pendingImportData else { return }
        pendingImportData = nil
        do {
            let count = try skillStore.importLibrary(data)
            libraryMessage = count == 1
                ? String(localized: "Imported 1 skill, disabled. Enable it from “Installed Skills”.")
                : String(localized: "Imported \(count) skills, disabled. Enable the ones you want from “Installed Skills”.")
        } catch {
            libraryMessage = String(localized: "Import failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Skill Row

    private func skillRow(_ skill: ClawHubSkill) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if let emoji = skill.metadata?.emoji {
                        Text(emoji)
                    }
                    Text(skill.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color(.label))

                    if skillStore.isInstalled(skill.slug) {
                        OGBadge(text: "Installed")
                    }
                }

                Text(skill.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    if let compat = skill.compatibility {
                        HStack(spacing: 3) {
                            Image(systemName: compat.icon)
                                .font(.caption2)
                            Text(compat.label)
                                .font(.caption2)
                        }
                        .foregroundStyle(compatibilityColor(compat))
                    }

                    if let downloads = skill.downloads, downloads > 0 {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.down.circle")
                                .font(.caption2)
                            Text("\(downloads)")
                                .font(.caption2)
                        }
                        .foregroundStyle(.secondary)
                    }

                    if let owner = skill.owner {
                        Text(owner)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            Image(systemName: "chevron.forward")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Loading

    private func loadSkills() async {
        isLoading = true
        errorMessage = nil
        canLoadMore = true
        do {
            let page = try await ClawHubService.shared.browse(sort: selectedSort.rawValue)
            // Rows are keyed on the slug, so a slug the page repeats is drawn once.
            skills = ClawHubSkill.firstOfEachSlug(page)
            isLoading = false
            canLoadMore = page.count >= 30
            await checkCompatibilityInBackground()
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func loadMore() async {
        guard !isLoading else { return }
        isLoading = true
        do {
            let more = try await ClawHubService.shared.browse(
                sort: selectedSort.rawValue,
                limit: 30,
                offset: skills.count
            )
            if more.isEmpty {
                canLoadMore = false
            } else {
                // A page can repeat a slug within itself as well as from the page before.
                skills = ClawHubSkill.firstOfEachSlug(skills + more)
                canLoadMore = more.count >= 30
            }
            isLoading = false
            await checkCompatibilityInBackground()
        } catch {
            isLoading = false
        }
    }

    private func searchSkills() async {
        guard !searchText.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        do {
            let results = try await ClawHubService.shared.search(query: searchText)
            skills = ClawHubSkill.firstOfEachSlug(results)
            isLoading = false
            await checkCompatibilityInBackground()
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    /// Check compatibility lazily — updates each skill as its metadata loads.
    ///
    /// Works from the list as it was when the check began, and writes each answer back to the row
    /// with that slug, wherever it is now. A sort, a search or Load More can replace the list
    /// between awaits: a write by position would then land on another skill's row, and reading by
    /// position past the new end would trap.
    private func checkCompatibilityInBackground() async {
        let checker = SkillCompatibilityChecker(
            nativeToolNames: Set(InstalledSkillStore.shared.installedSkills.map(\.slug))
        )
        let snapshot = skills
        // Process in parallel batches of 5 to avoid hammering the API
        for batchStart in stride(from: 0, to: snapshot.count, by: 5) {
            let batch = snapshot[batchStart..<min(batchStart + 5, snapshot.count)]
            await withTaskGroup(of: (String, ClawHubSkillMetadata?, SkillCompatibility).self) { group in
                for skill in batch {
                    group.addTask {
                        do {
                            let content = try await ClawHubService.shared.readFile(slug: skill.slug)
                            let meta = ClawHubService.shared.parseMetadata(from: content)
                            let compat = checker.check(skill: skill, content: content)
                            return (skill.slug, meta, compat)
                        } catch {
                            return (skill.slug, nil, .openclawRequired)
                        }
                    }
                }
                for await (slug, meta, compat) in group {
                    ClawHubSkill.record(metadata: meta, compatibility: compat, forSlug: slug, in: &skills)
                }
            }
        }
    }

    // MARK: - Helpers

    private func compatibilityIcon(_ compat: SkillCompatibility) -> String {
        compat.icon
    }

    private func compatibilityColor(_ compat: SkillCompatibility) -> Color {
        switch compat {
        case .compatible: return OGTheme.okLabel
        case .partiallyCompatible: return OGTheme.warnLabel
        case .openclawRequired: return AppAccent.color
        }
    }
}

// MARK: - Skill Detail Sheet

struct SkillDetailSheet: View {
    let skill: ClawHubSkill
    @ObservedObject var skillStore: InstalledSkillStore
    @Binding var installingSlug: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @State private var content: String?
    @State private var isLoadingContent = false
    @State private var installError: String?

    private var isInstalled: Bool { skillStore.isInstalled(skill.slug) }
    private var isInstalling: Bool { installingSlug == skill.slug }

    var body: some View {
        NavigationStack {
            List {
                // MARK: Overview
                Section {
                    if let emoji = skill.metadata?.emoji {
                        LabeledContent("Icon", value: emoji)
                    }
                    if let owner = skill.owner {
                        LabeledContent("Author", value: owner)
                    }
                    if let version = skill.version {
                        LabeledContent("Version", value: version)
                    }
                    if let downloads = skill.downloads {
                        LabeledContent("Downloads", value: "\(downloads)")
                    }
                } header: {
                    Text(skill.name)
                        .font(.title3.weight(.semibold))
                }

                // MARK: Description
                Section {
                    Text(skill.description)
                        .font(.body)
                        .foregroundStyle(Color(.label))
                }

                // MARK: Compatibility
                if let compat = skill.compatibility {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: compat.icon)
                                .foregroundStyle(compatColor(compat))
                            Text(compat.label)
                                .font(.body)
                                .foregroundStyle(Color(.label))
                        }

                        if compat == .openclawRequired {
                            Text("This skill requires an OpenClaw gateway to run. It uses shell commands or binaries not available on iOS.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if compat == .partiallyCompatible {
                            Text("Some features of this skill can run on-device with native tools. Full functionality requires OpenClaw.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("This skill runs fully on-device using native tools and configured API keys.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Compatibility")
                    }
                }

                // MARK: Skill Content Preview
                Section {
                    if isLoadingContent {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    } else if let content {
                        Text(stripFrontmatter(content).prefix(600) + (content.count > 600 ? "..." : ""))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                } header: {
                    Text("Skill Prompt")
                }

                // MARK: Requirements
                if let meta = skill.metadata {
                    Section {
                        if let env = meta.requiredEnv, !env.isEmpty {
                            LabeledContent("API Keys", value: env.joined(separator: ", "))
                        }
                        if let bins = meta.requiredBins, !bins.isEmpty {
                            LabeledContent("Binaries", value: bins.joined(separator: ", "))
                        }
                        if let os = meta.os, !os.isEmpty {
                            LabeledContent("OS", value: os.joined(separator: ", "))
                        }
                    } header: {
                        Text("Requirements")
                    }
                }

                // MARK: Install / Uninstall
                Section {
                    if let error = installError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(OGTheme.errorLabel)
                    }

                    if isInstalled {
                        Button(role: .destructive) {
                            skillStore.uninstall(slug: skill.slug)
                            dismiss()
                        } label: {
                            Label("Remove Skill", systemImage: "trash")
                        }
                    } else {
                        Button {
                            Task { await installSkill() }
                        } label: {
                            HStack {
                                if isInstalling {
                                    ProgressView()
                                        .scaleEffect(0.8)
                                } else {
                                    Image(systemName: "arrow.down.circle.fill")
                                }
                                Text(isInstalling ? "Installing..." : "Install Skill")
                            }
                        }
                        .disabled(isInstalling)
                        .tint(accent)
                    }
                }
            }
            .navigationTitle("Skill Details")
            .navigationBarTitleDisplayMode(.inline)
            .ogFormStyle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await loadContent() }
        }
        .presentationDetents([.large])
    }

    private func loadContent() async {
        isLoadingContent = true
        do {
            content = try await ClawHubService.shared.downloadSkillContent(slug: skill.slug)
        } catch {
            content = String(localized: "Failed to load: \(error.localizedDescription)")
        }
        isLoadingContent = false
    }

    private func installSkill() async {
        installingSlug = skill.slug
        installError = nil
        do {
            let skillContent: String
            if let existing = content {
                skillContent = existing
            } else {
                skillContent = try await ClawHubService.shared.downloadSkillContent(slug: skill.slug)
            }
            let compat = skill.compatibility ?? .openclawRequired
            skillStore.install(skill: skill, content: skillContent, compatibility: compat)
            dismiss()
        } catch {
            installError = error.localizedDescription
        }
        installingSlug = nil
    }

    private func compatColor(_ compat: SkillCompatibility) -> Color {
        switch compat {
        case .compatible: return OGTheme.okLabel
        case .partiallyCompatible: return OGTheme.warnLabel
        case .openclawRequired: return AppAccent.color
        }
    }

    private func stripFrontmatter(_ content: String) -> String {
        let lines = content.components(separatedBy: "\n")
        guard let first = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return content
        }
        let after = lines.index(after: first)
        guard let second = lines[after...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            return content
        }
        return lines[(second + 1)...].joined(separator: "\n")
    }
}
