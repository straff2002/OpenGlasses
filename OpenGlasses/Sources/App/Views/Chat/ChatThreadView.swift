import SwiftUI
import Combine
import PDFKit
import UniformTypeIdentifiers

/// A live, continuable conversation thread — scrollable message history + a docked composer.
/// This is where a glasses-off user lives: type, get an answer rendered with markdown/code,
/// keep going. Reads/writes through `ConversationStore` + `AppState.sendTextMessage`.
struct ChatThreadView: View {
    let threadId: String
    /// Plan LQ §7: whether opening the view makes this the open conversation. The Chat tab
    /// activates on appear; Memory opens a conversation to read, and only a message sent from it
    /// makes it the one the next voice turn joins.
    let activation: ChatThreadActivation

    @EnvironmentObject var appState: AppState
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    @State private var opening: ChatThreadOpening
    @State private var speakReplies = false
    @State private var showModelPicker = false
    @State private var showPersonaPicker = false
    @State private var showFileImporter = false
    @State private var editingMessageId: String?
    @State private var editingText = ""
    @State private var attachNotice: String?
    /// Raised when making this thread the live one would take the technician out of an open job.
    @State private var pendingLeaveJob: JobThreadQuestion?
    /// The report screen for one reply, asked for from its bubble (Plan MH P1).
    @State private var replyReport: ReportScreenRequest?

    @ObservedObject private var weatherThreads = WeatherAttributionThreads.shared

    private let bottomAnchor = "chat-bottom"

    init(threadId: String, activation: ChatThreadActivation = .onAppear) {
        self.threadId = threadId
        self.activation = activation
        _opening = State(initialValue: ChatThreadOpening(activation: activation))
    }

    /// Plan LU P1b: the page the Chat list opens for a private conversation it started. It has no
    /// stored thread, and it closes when the private conversation ends.
    static let privateRoute = "private-conversation"

    private var store: ConversationStore { appState.conversationStore }
    private var thread: ConversationThread? { store.threads.first { $0.id == threadId } }
    private var isPrivateRoute: Bool { threadId == Self.privateRoute }

    /// Plan LU P1b: this page is the private conversation now. The Chat list's private page always
    /// is while one is open; a stored thread's page is when it is the active thread the wearer was
    /// in as the private conversation started (from this page's menu, by voice or on the watch).
    /// A page opened to read (Memory) never is. While it is, the page draws the private transcript
    /// and the badge, and what is typed on it goes to the private conversation — never into the
    /// stored thread, which comes back unchanged at the end.
    private var showsPrivate: Bool {
        guard appState.privateConversation.isActive else { return false }
        return isPrivateRoute || (activation == .onAppear && store.activeThreadId == threadId)
    }
    private var isThinking: Bool { appState.isProcessing && store.activeThreadId == threadId }

    /// The live, partially-streamed reply for this thread (on-device provider), if any.
    private var streamingText: String? {
        guard let turn = appState.streamingTurn, turn.threadId == threadId,
              !turn.text.isEmpty else { return nil }
        return turn.text
    }

    var body: some View {
        VStack(spacing: 0) {
            messageList

            if let attachNotice { noticeBanner(attachNotice) }
            if !Config.conversationPersistenceEnabled && !showsPrivate { persistenceBanner }

            Divider()
            ManualSelectionButton(store: store, threadID: threadId)
                .padding(.horizontal, 16)
            ChatComposer(
                autoFocus: thread?.messages.isEmpty ?? false,
                onAttachDocument: { showFileImporter = true }
            ) { text, image in
                send(text, image)
            }
        }
        .navigationTitle(showsPrivate ? PrivateConversationPolicy.placeholderText
                                      : (thread?.title ?? String(localized: "Chat")))
        .navigationBarTitleDisplayMode(.inline)
        // Plan BQ P3: let Siri resolve "this" to the open thread (titles/summary only —
        // same shape the Spotlight index donates; hipaaMode disables inside the modifier).
        // Plan LU: nothing while the page is a private conversation.
        .siriOnscreenContent((showsPrivate ? nil : thread).map { thread in
            GlassesContentEntity(record: IndexableRecord(
                contentType: .conversation,
                itemId: thread.id,
                title: thread.title,
                text: thread.listSummary ?? "",
                keywords: [],
                date: thread.updatedAt
            ))
        })
        .toolbar { toolbarContent }
        .onAppear(perform: resumeIfNeeded)
        .onDisappear(perform: pruneIfEmpty)
        // The Chat list's private page has nothing to show once the conversation it was for ends.
        .onChange(of: appState.privateConversation.isActive) { _, isActive in
            if !isActive && isPrivateRoute { dismiss() }
        }
        .sheet(isPresented: $showModelPicker, onDismiss: reloadHistory) {
            ModelPickerSheet(appState: appState)
        }
        .sheet(isPresented: $showPersonaPicker, onDismiss: reloadHistory) {
            PersonaPickerSheet(appState: appState)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf, .plainText, .commaSeparatedText],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .alert("Edit message", isPresented: editingBinding) {
            TextField("Message", text: $editingText)
            Button("Send", action: commitEdit)
            Button("Cancel", role: .cancel) { editingMessageId = nil }
        }
        .jobThreadQuestionAlert($pendingLeaveJob) { _ in
            appState.activateConversationThread(threadId, confirmed: true)
        }
        .replyReportSheet($replyReport)
    }

    /// "Report this reply" for a stored reply, or nil when the bubble should not offer it.
    private func reportAction(for message: ConversationMessage) -> (() -> Void)? {
        guard let request = appState.replyReportRequest(threadId: threadId, message: message) else { return nil }
        return { replyReport = request }
    }

    private var editingBinding: Binding<Bool> {
        Binding(get: { editingMessageId != nil }, set: { if !$0 { editingMessageId = nil } })
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if showsPrivate {
                        PrivateConversationMessages()
                    } else if let thread, !thread.messages.isEmpty {
                        ForEach(thread.messages) { message in
                            MessageBubble(
                                message: message,
                                onEdit: message.role == "user" ? { beginEdit(message) } : nil,
                                onRegenerate: isLastAssistant(message) ? { regenerate() } : nil,
                                onReport: reportAction(for: message)
                            )
                        }
                    } else {
                        emptyPrompt
                    }
                    if showsPrivate {
                        // The private messages draw their own in-flight indicator.
                    } else if let streamingText {
                        StreamingBubble(text: streamingText)
                    } else if isThinking {
                        TypingIndicator()
                    }
                    // A weather answer in this thread came from WeatherKit, and Apple requires its
                    // credit wherever that data is displayed.
                    if !showsPrivate, weatherThreads.contains(threadId) {
                        WeatherAttributionView()
                            .padding(.top, 4)
                    }
                    Color.clear.frame(height: 1).id(bottomAnchor)
                }
                .padding()
            }
            .onChange(of: thread?.messages.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: appState.privateConversation.transcript.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: showsPrivate) { _, _ in scrollToBottom(proxy, animated: false) }
            .onChange(of: isThinking) { _, _ in scrollToBottom(proxy) }
            .onChange(of: streamingText) { _, _ in scrollToBottom(proxy) }
            .onAppear { scrollToBottom(proxy, animated: false) }
            // A citation under an answer opens the page it came from (Plan EK P3). Handed down
            // rather than reached for, so a bubble stays ignorant of vaults.
            .environment(\.citationOpener, appState.citationOpener)
        }
    }

    private var emptyPrompt: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.largeTitle)
                .foregroundStyle(accent)
            Text("Ask anything")
                .font(.headline)
            Text("Type a message below to start.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    private var persistenceBanner: some View {
        Text("Conversation history is off — messages won't be saved. Enable it in Settings.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemBackground))
    }

    private func noticeBanner(_ text: String) -> some View {
        OGNotice(text: text, systemImage: "paperclip")
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .transition(.opacity)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Plan LU P1b: the lock and Private in the title's place, its tap offering End.
        if showsPrivate {
            ToolbarItem(placement: .principal) {
                PrivateConversationBadge()
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Toggle(isOn: $speakReplies) { Label("Speak replies", systemImage: "speaker.wave.2") }
                Button { showModelPicker = true } label: { Label("Switch model", systemImage: "cpu") }
                Button { showPersonaPicker = true } label: { Label("Switch persona", systemImage: "person.2") }
                // A private conversation has no transcript to share (Plan LU §3).
                if !showsPrivate, let thread, !thread.messages.isEmpty {
                    ShareLink(item: Self.threadAsText(thread)) { Label("Share transcript", systemImage: "square.and.arrow.up") }
                }
                if !appState.privateConversation.isActive {
                    PrivateConversationStartButton()
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Chat options")
        }
    }

    // MARK: - Actions

    private func isLastAssistant(_ message: ConversationMessage) -> Bool {
        message.role == "assistant" && message.id == thread?.messages.last?.id && !appState.isProcessing
    }

    private func resumeIfNeeded() {
        // The Chat list's private page belongs to no stored thread, so there is nothing to resume.
        guard !isPrivateRoute else { return }
        opening.appeared(activate: activateThread)
    }

    /// Make this thread the one new messages append to, and load its history into the LLM context.
    /// One seam, shared with the dock's conversation page — resuming has to mean the same thing
    /// wherever it is asked for.
    ///
    /// While a job owns another conversation this raises the question rather than switching: simply
    /// opening a thread to read it must not quietly move the job's turns into it (Plan FO P1).
    ///
    /// Plan LU §8: making a stored thread the live one — opening it from the list, or typing,
    /// regenerating or editing on a page that isn't the private one — is opening another
    /// conversation, so a private one open now ends first. Never called on the private page.
    private func activateThread() {
        guard !isPrivateRoute else { return }
        appState.notePrivateEvent(.otherConversationOpened)
        if let question = appState.activateConversationThread(threadId) {
            pendingLeaveJob = question
        }
    }

    private func send(_ text: String, _ image: Data?) {
        // Plan LU P1b: on the private page what is typed goes to the private conversation, and the
        // stored thread is neither activated nor titled from it. Typed on any other page while one
        // is open, it ends it first: that page's thread is the one being talked in.
        let privateTurn = showsPrivate
        // The Chat list's private page, once its conversation has ended, has no thread to send to.
        if isPrivateRoute && !privateTurn { return }
        if !privateTurn { activateThread() }
        Task {
            await appState.sendTextMessage(text, imageData: image, speakResponse: speakReplies)
            if !privateTurn { store.applyAutoTitleIfNeeded(threadId) }
        }
    }

    /// Reload the conversation into the LLM context — used after switching model/persona (which may
    /// clear the LLM's in-memory history) so the conversation keeps its context. While a private
    /// conversation is open the model's context is its transcript, never the stored thread's.
    private func reloadHistory() {
        if appState.privateConversation.isActive {
            appState.llmService.loadConversationHistory(appState.privateConversation.transcript.replayMessages())
        } else {
            appState.llmService.loadConversationHistory(store.replayMessages(for: threadId))
        }
    }

    /// Re-run the last reply: drop the last user+assistant pair and resend the user's text.
    private func regenerate() {
        guard !appState.isProcessing, let thread,
              let lastUser = thread.messages.last(where: { $0.role == "user" }) else { return }
        let text = lastUser.content
        activateThread()
        store.truncate(from: lastUser.id, in: threadId)
        reloadHistory()
        Task {
            await appState.sendTextMessage(text, speakResponse: speakReplies)
            store.applyAutoTitleIfNeeded(threadId)
        }
    }

    private func beginEdit(_ message: ConversationMessage) {
        guard !appState.isProcessing else { return }
        editingMessageId = message.id
        editingText = message.content
    }

    /// Commit an edit: truncate the thread from the edited message and resend the new text.
    private func commitEdit() {
        guard let id = editingMessageId else { return }
        editingMessageId = nil
        let text = editingText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !appState.isProcessing else { return }
        activateThread()
        store.truncate(from: id, in: threadId)
        reloadHistory()
        Task {
            await appState.sendTextMessage(text, speakResponse: speakReplies)
            store.applyAutoTitleIfNeeded(threadId)
        }
    }

    // MARK: - Document attach (chat over your files)

    private func handleFileImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        Task { await ingestDocument(url) }
    }

    private func ingestDocument(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let (name, text) = Self.extractText(from: url), !text.isEmpty else {
            showNotice(String(localized: "Couldn't read that file."))
            return
        }
        attachNotice = String(localized: "Indexing \(name)…")
        let ref = await appState.documentStore.ingest(name: name, text: text)
        let notice = ref != nil
            ? String(localized: "📎 \(name) added — ask me about it.")
            : String(localized: "Couldn't index \(name).")
        showNotice(notice)
    }

    private func showNotice(_ text: String) {
        attachNotice = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if attachNotice == text { attachNotice = nil }
        }
    }

    /// Extract text from a PDF (PDFKit) or a UTF-8 text/CSV file. No OCR — scanned PDFs yield empty.
    private static func extractText(from url: URL) -> (name: String, text: String)? {
        let name = url.lastPathComponent
        if url.pathExtension.lowercased() == "pdf" {
            guard let doc = PDFDocument(url: url) else { return nil }
            return (name, doc.string ?? "")
        }
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            return (name, text)
        }
        return nil
    }

    /// Drop a thread the user opened but never used, so empty "New Conversation" shells
    /// don't accumulate in the list.
    private func pruneIfEmpty() {
        if let thread, thread.messages.isEmpty, (thread.manualIDs ?? []).isEmpty { store.deleteThread(threadId) }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchor, anchor: .bottom)
        }
    }

    /// The shared transcript. The header says the assistant's turns are AI-generated and by what
    /// (Plan HQ P1 item 4): a thread does not record the model that answered it, so it names the
    /// assistant rather than guess at a model.
    static func threadAsText(_ thread: ConversationThread) -> String {
        var text = "# \(thread.title)\n"
        text += String(localized: "Date: \(thread.createdAt.formatted())") + "\n"
        text += String(localized: "Assistant turns are AI-generated by \(aiAuthorName(for: thread))") + "\n\n"
        for msg in thread.messages {
            let role = msg.role == "user" ? String(localized: "You") : String(localized: "AI")
            text += "**\(role)**: \(msg.content)\n\n"
        }
        return text
    }

    /// Who wrote the assistant's turns, for the share header. `ConversationThread` carries no
    /// model identifier today; when it does, this is where it is named.
    static func aiAuthorName(for thread: ConversationThread) -> String {
        "Avenkin AI"
    }
}

/// Assistant bubble for an in-flight, streaming reply (on-device provider). Mirrors the
/// assistant side of `MessageBubble` but renders live partial text with no timestamp.
///
/// Shared with the dock's conversation page, like `MessageBubble` beside it: the two surfaces
/// render the same conversation and a reply that looked different depending on which one you were
/// looking at would be two designs for one thing.
struct StreamingBubble: View {
    let text: String

    var body: some View {
        HStack {
            MessageContentView(text: text)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(OGTheme.card, in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 48)
        }
        .accessibilityLabel("AI is replying: \(text)")
    }
}

/// Three-dot "assistant is thinking" indicator shown while a reply is in flight. Shared with the
/// dock's conversation page.
struct TypingIndicator: View {
    @State private var phase = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let timer = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { i in
                Circle()
                    .fill(Color(.tertiaryLabel))
                    .frame(width: 7, height: 7)
                    // Reduce Motion holds the three dots still: what they say is
                    // "a reply is coming", and the travelling dot isn't carrying it.
                    .opacity(reduceMotion ? 0.6 : (phase == i ? 1 : 0.3))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(OGTheme.card, in: RoundedRectangle(cornerRadius: 16))
        .onReceive(timer) { _ in
            guard !reduceMotion else { return }
            phase = (phase + 1) % 3
        }
        .accessibilityLabel("Assistant is typing")
    }
}

/// Plan LQ §7 — when a conversation opened on the phone becomes the open one.
enum ChatThreadActivation: Equatable, Sendable {
    /// The Chat tab: opening it is choosing to carry on with it.
    case onAppear
    /// Memory: opening it is reading it. Only sending a message from it activates it, through the
    /// same `activateThread()` and its job question.
    case onSend
}

/// What opening a thread view does, kept out of the view so it is tested headlessly. Sending always
/// activates (each send path calls `activateThread()` itself); appearing activates once, and only
/// for `.onAppear`.
struct ChatThreadOpening: Equatable, Sendable {
    let activation: ChatThreadActivation
    private(set) var didAppear = false

    init(activation: ChatThreadActivation) {
        self.activation = activation
    }

    mutating func appeared(activate: () -> Void) {
        guard !didAppear else { return }
        didAppear = true
        if activation == .onAppear { activate() }
    }
}
