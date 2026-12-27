import SwiftUI

/// Chat tab root — a list of conversation threads plus a live, continuable chat view.
/// Subsumes the old read-only History tab: tap a thread to keep chatting, or start a new one.
struct ChatListView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject private var strip: TabStripModel
    @State private var path: [String] = []
    /// When on, the list shows only the active project's (Persona's) threads (Plan AN).
    @State private var projectScoped = false
    /// Raised when "New chat" would take the technician out of an open job (Plan FO P1).
    @State private var pendingLeaveJob: JobThreadQuestion?
    @State private var query = ""
    /// The last finished search, or nil when nothing is being searched for.
    @State private var hits: [ConversationSearch.Hit]?

    /// Observed, not read through `appState`, which does not announce the store's changes. Without
    /// this a swipe left the list drawn from the rows before it, and the next swipe's offset, looked
    /// up in those, deleted a different conversation.
    @ObservedObject var store: ConversationStore
    private var activeProjectId: String? { appState.activePersona?.id }
    private var activeProjectName: String? { appState.activePersona?.displayName }

    private var sortedThreads: [ConversationThread] {
        let base = (projectScoped && activeProjectId != nil)
            ? store.threads(forPersona: activeProjectId)
            : store.threads
        return base.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// What a search depends on: a new message, a deletion or another project searches again.
    private struct SearchKey: Equatable {
        let query: String
        let threadIDs: [String]
        let newest: Date?
    }

    private var searchKey: SearchKey {
        let threads = sortedThreads
        return SearchKey(query: query, threadIDs: threads.map(\.id), newest: threads.first?.updatedAt)
    }

    private func search() async {
        let words = query
        guard !ConversationSearch.words(in: words).isEmpty else {
            hits = nil
            return
        }
        // Wait for a pause in the typing; the next key cancels this.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let found = await ConversationSearch.hits(for: words, in: sortedThreads)
        guard !Task.isCancelled else { return }
        hits = found
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.isLocked {
                    lockedView
                } else if store.threads.isEmpty {
                    emptyView
                } else {
                    threadList
                }
            }
            .navigationTitle("Chat")
            .toolbar {
                if let activeProjectName, !store.isLocked {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Picker("Scope", selection: $projectScoped) {
                                Text("All conversations").tag(false)
                                Text("\(activeProjectName) only").tag(true)
                            }
                        } label: {
                            Label(projectScoped ? activeProjectName : String(localized: "All"),
                                  systemImage: projectScoped ? "folder.fill" : "tray.full")
                        }
                        .accessibilityLabel("Filter conversations by project")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // A tap starts a new chat, as ever; held, it also offers a private conversation
                    // (Plan LU P1b), which opens a page of its own — there is no thread to list.
                    Menu {
                        Button { Task { await startNewChat() } } label: {
                            Label("New chat", systemImage: "square.and.pencil")
                        }
                        if !appState.privateConversation.isActive {
                            PrivateConversationStartButton(onStarted: openPrivatePage)
                        }
                    } label: {
                        Image(systemName: "square.and.pencil")
                    } primaryAction: {
                        Task { await startNewChat() }
                    }
                    .accessibilityLabel("New chat")
                    .accessibilityIdentifier("chatListNewChat")
                    .accessibilityAction(named: Text(PrivateConversationLines.startMenuItem)) {
                        guard !appState.privateConversation.isActive,
                              appState.startPrivateFromButton() == nil else { return }
                        openPrivatePage()
                    }
                    .disabled(store.isLocked)
                }
            }
            .navigationDestination(for: String.self) { id in
                ChatThreadView(threadId: id,
                               openAtMessageID: hits?.first { $0.threadID == id }?.messageID)
            }
        }
        // The bottom strip (Plan KY): New conversation, unless the store is locked, and out of the
        // way over an open conversation, which has its own composer.
        .onChange(of: store.isLocked, initial: true) { _, locked in strip.facts.historyLocked = locked }
        .onChange(of: path.isEmpty, initial: true) { _, atList in strip.facts.historyThreadOpen = !atList }
        .onChange(of: strip.request) { _, _ in
            if strip.take(.newConversation) { Task { await startNewChat() } }
        }
        .onChange(of: sortedThreads.map(\.id), initial: true) { _, _ in
            // Structure only: no thread ids, titles, or conversation content leave the store.
            // This gives a future UIKit list assertion the row count and active screen that the
            // TestFlight crash report itself omits.
            PrivacyLog.app(.listUpdated, detail: PrivacyToken("ChatListView"),
                           count: sortedThreads.count)
        }
        .jobThreadQuestionAlert($pendingLeaveJob) { _ in
            appState.guidedJobFlow.confirmLeaveJobThread()
            Task { await performNewChat() }
        }
        // A conversation another tab asked to show — the Job tab's "Open conversation" (Plan FO
        // P2). `initial: true` because a tab's content is built lazily: the request is usually
        // already standing by the time this view first appears.
        //
        // Nothing here changes which thread is active. Whoever set this has already been through
        // `GuidedJobFlow`, which resumed the thread properly — id *and* history — and this only
        // puts the page in front of the wearer.
        .onChange(of: appState.chatThreadToOpen, initial: true) { _, requested in
            guard let requested, store.threads.contains(where: { $0.id == requested }) else { return }
            if path.last != requested { path.append(requested) }
            appState.chatThreadToOpen = nil
        }
        // Plan MB: a tab root, so a crash on it names it.
        .diagnosticScreen()
    }

    private var threadList: some View {
        // One snapshot for the rows and the swipe: the offsets `onDelete` hands back index the
        // rows as drawn, and the store can re-sort or prune them before the swipe lands.
        // Each section's offsets index that section's rows, so each deletes from its own slice.
        let found = hits.map { Dictionary($0.map { ($0.threadID, $0) }, uniquingKeysWith: { first, _ in first }) }
        let words = ConversationSearch.words(in: query)
        let sections = ConversationContinuity.dateSections(
            sortedThreads.filter { found == nil || found?[$0.id] != nil })
        return List {
            SearchHelpLine("Search titles and messages", query: query)
            ForEach(sections) { section in
                Section(ConversationContinuity.title(for: section.bucket)) {
                    ForEach(section.threads) { thread in
                        NavigationLink(value: thread.id) {
                            ThreadRow(thread: thread, excerpt: found?[thread.id]?.excerpt, words: words)
                        }
                    }
                    .onDelete { offsets in
                        ListDeletion.ids(at: offsets, in: section.threads)
                            .forEach { store.deleteThread($0) }
                    }
                }
            }
        }
        .ogFormStyle()
        .overlay {
            if hits?.isEmpty == true { ContentUnavailableView.search(text: query) }
        }
        .searchable(text: $query)
        .task(id: searchKey) { await search() }
    }

    private var emptyView: some View {
        ContentUnavailableView {
            Label("No conversations yet", systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text("Start a chat by typing a message.")
        } actions: {
            Button { Task { await startNewChat() } } label: {
                Label("New Chat", systemImage: "square.and.pencil")
            }
            .buttonStyle(.ogProminentCompact)
        }
    }

    private var lockedView: some View {
        ContentUnavailableView {
            Label("Conversations Locked", systemImage: "lock.fill")
        } description: {
            Text("Authenticate to view your encrypted conversations.")
        } actions: {
            Button {
                Task { await store.unlock() }
            } label: {
                Label("Unlock", systemImage: "faceid")
            }
            .buttonStyle(.ogProminentCompact)
        }
    }

    /// The UI's new-conversation action is a conversation reset like any other, so it goes through
    /// the same coordinator as the spoken command and the model's tool call. Starting a thread here
    /// on its own would make a blank page while every backend — a live session, the gateway agent —
    /// carried on remembering the conversation the wearer just left.
    private func startNewChat() async {
        // A job owns its conversation, so "New chat" asks before it walks out of one (Plan FO P1).
        // The reset itself is untouched — only the question is new.
        if let question = appState.guidedJobFlow.raiseLeaveJobThreadQuestion() {
            pendingLeaveJob = question
            return
        }
        await performNewChat()
    }

    /// The private conversation's page: its badge, its transcript and a composer whose turns go to
    /// it. It closes when the private conversation ends (`ChatThreadView.privateRoute`).
    private func openPrivatePage() {
        if path.last != ChatThreadView.privateRoute { path.append(ChatThreadView.privateRoute) }
    }

    private func performNewChat() async {
        let report = await appState.conversationReset.requestReset(source: .userInterface)
        // No thread on the held-back path: the coordinator did not retire anything, and a fresh
        // page would be the exact false confirmation this routing exists to avoid.
        guard report.didRetireLocalContext, let threadId = store.activeThreadId else { return }
        path.append(threadId)
    }
}

// MARK: - Thread Row

private struct ThreadRow: View {
    let thread: ConversationThread
    /// The part of a message a search matched, shown in place of the summary.
    var excerpt: String?
    var words: [String] = []

    private var displaySummary: String? {
        // Plan LQ §6: the conversation's note, when it has one, in place of the word-prefix summary.
        if let summary = thread.listSummary, !summary.isEmpty { return summary }
        // A conversation only agents have written in shows the newest thing one said.
        return ConversationStore.generateSummary(from: thread.messages)
            ?? (thread.messages.allSatisfy(\.isFromAgent) ? thread.messages.last?.content : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(thread.title)
                    .font(.headline)
                    .lineLimit(2)
                Spacer()
                Text(thread.updatedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let excerpt {
                Text(ConversationSearch.emphasized(excerpt, words: words))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            } else if let summary = displaySummary {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            HStack(spacing: 6) {
                let turnCount = thread.messages.filter { $0.role == "user" }.count
                Label("\(turnCount) turn\(turnCount == 1 ? "" : "s")", systemImage: "bubble.left.and.bubble.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if thread.messages.contains(where: { $0.imageAttached }) {
                    Label("Photos", systemImage: "camera.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                OGChip(text: thread.mode.capitalized)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(thread.title). \(excerpt ?? displaySummary ?? ""). \(thread.messages.filter { $0.role == "user" }.count) turns. \(thread.mode) mode")
    }
}
