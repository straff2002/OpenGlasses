import SwiftUI

/// The conversation page's other half: which conversation this is, how to start a new one, and how
/// to get back into an earlier one.
///
/// The page used to be a transcript and nothing else, with no way to say which conversation the next
/// thing said would join or to pick an earlier one back up. Naming the active thread and offering
/// the last one back is the fix. (Voice turns now continue their conversation outright; it ends on
/// New conversation or after a long quiet spell — see `JobThreadPolicy.conversationIdleGap`.)
struct ConversationPageHeader: View {
    @EnvironmentObject var appState: AppState
    /// Observed directly: a nested `ObservableObject`'s changes don't republish through
    /// `appState`, so without this the header would keep naming a thread that had already ended.
    @ObservedObject var store: ConversationStore
    @Environment(\.appAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The header's touch targets: the title and its two buttons. Bigger than the 44 pt floor —
    /// they are reached for mid-job, with a thumb, often without looking.
    @ScaledMetric(relativeTo: .body) private var target: CGFloat = 56

    @State private var showingSwitcher = false
    /// Raised when starting a new conversation would take the technician out of an open job.
    @State private var pendingLeaveJob: JobThreadQuestion?

    private var title: String { ConversationContinuity.headerTitle(for: store) }
    private var hasThreads: Bool { !store.threads.isEmpty }
    /// Plan LU P1b: a private conversation is open, so the header names it rather than the stored
    /// conversation that stays active underneath.
    private var isPrivate: Bool { appState.privateConversation.isActive }

    var body: some View {
        Group {
            // At accessibility sizes the title takes the header's full width, with the two buttons
            // on a row of their own: beside them it had about half the width, and a word as long
            // as "conversation" no longer fitted on a line.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    titleButton
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        actionButtons
                    }
                }
            } else {
                HStack(spacing: 4) {
                    titleButton
                    actionButtons
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(OGTheme.card)
        )
        .sheet(isPresented: $showingSwitcher) {
            ConversationSwitcherSheet(store: store)
                .environmentObject(appState)
        }
        .jobThreadQuestionAlert($pendingLeaveJob) { asked in
            switch asked.requested {
            case .newChat:
                appState.guidedJobFlow.requestNewChat(confirmed: true)
            case .switchThread(let id):
                appState.activateConversationThread(id, confirmed: true)
            }
        }
    }

    /// Which conversation this is; a tap opens the switcher. While private, the Private badge,
    /// whose tap offers End.
    @ViewBuilder
    private var titleButton: some View {
        if isPrivate {
            HStack(spacing: 0) {
                PrivateConversationBadge(minHeight: target)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: target, alignment: .leading)
        } else {
            storedTitleButton
        }
    }

    private var storedTitleButton: some View {
        Button {
            showingSwitcher = true
        } label: {
            HStack(spacing: 4) {
                // Wraps rather than truncating: a title cut to one line at large text sizes
                // drops the words that say which conversation this is.
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.label))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            // The whole of the pill up to the buttons, not just the words.
            .frame(maxWidth: .infinity, minHeight: target, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isLocked)
        .accessibilityLabel("Conversation: \(title)")
        .accessibilityHint(hasThreads
                           ? "Double-tap to switch to an earlier conversation."
                           : "No earlier conversations yet.")
    }

    /// Carry on with the last conversation (only while nothing is active), and start a new one.
    @ViewBuilder
    private var actionButtons: some View {
        // Only while nothing is active — after New conversation, a deletion, or a launch whose
        // saved session had gone stale. Without it the last conversation is unreachable in one
        // gesture.
        if !isPrivate, let resumable = ConversationContinuity.resumableThread(in: store) {
            Button {
                resume(resumable.id)
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.title3.weight(.semibold))
                    .frame(width: target, height: target)
                    // Without a shape, the button's hit and accessibility area is the glyph alone.
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(accent)
            .accessibilityLabel("Carry on with \(resumable.title)")
            .accessibilityHint("Picks the last conversation back up, with everything already said in context.")
        }

        // A tap starts a new conversation, as it always has; held, it offers the other way to
        // start one, a private conversation (Plan LU P1b). VoiceOver reaches it as a named action.
        Menu {
            Button {
                newConversation()
            } label: {
                Label("New conversation", systemImage: "square.and.pencil")
            }
            if !isPrivate {
                PrivateConversationStartButton()
            }
        } label: {
            Image(systemName: "square.and.pencil")
                .font(.title3.weight(.semibold))
                .frame(width: target, height: target)
                .contentShape(Rectangle())
        } primaryAction: {
            newConversation()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .disabled(store.isLocked)
        .accessibilityLabel("New conversation")
        .accessibilityHint("Ends this one. What you say next starts a fresh conversation.")
        .accessibilityIdentifier("conversationHeaderNewConversation")
        .accessibilityAction(named: Text(PrivateConversationLines.startMenuItem)) {
            guard !isPrivate else { return }
            appState.startPrivateFromButton()
        }
    }

    /// End the current thread cleanly and clear the model's context, so the next thing said
    /// starts somewhere new. Nothing is deleted — the thread it ends is in the switcher and in
    /// the Chat tab a moment later.
    /// The two-step resume, through the one seam the Chat tab also uses.
    private func resume(_ threadId: String) {
        if let question = appState.activateConversationThread(threadId) {
            pendingLeaveJob = question
        }
    }

    private func newConversation() {
        // Through the job chokepoint (Plan FO P1): with a job running this is the one tap that can
        // take the technician out of the job's conversation, so it asks first rather than silently
        // leaving it. With no job it does exactly what it always did.
        if let question = appState.guidedJobFlow.requestNewChat() {
            pendingLeaveJob = question
        }
    }
}

// MARK: - Switcher

/// Recent conversations: pick one to carry on with, or delete one — or all of them.
///
/// A sheet rather than a menu because two of the three things it does need rows: a swipe needs
/// something to swipe, and a date needs somewhere to sit.
struct ConversationSwitcherSheet: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var store: ConversationStore
    @Environment(\.dismiss) private var dismiss

    @State private var pendingDeletion: ConversationContinuity.DeletionScope?
    @State private var pendingLeaveJob: JobThreadQuestion?

    private var threads: [ConversationThread] { ConversationContinuity.recentThreads(in: store) }

    var body: some View {
        NavigationStack {
            Group {
                if threads.isEmpty {
                    ContentUnavailableView {
                        Label("No conversations yet", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("Talk or type a message, and it will show up here.")
                    }
                } else {
                    list
                }
            }
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .ogFormStyle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if !threads.isEmpty {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Delete All", role: .destructive) {
                            pendingDeletion = ConversationContinuity.deleteAllScope(in: store)
                        }
                    }
                }
            }
            .alert(pendingDeletion?.confirmTitle ?? "",
                   isPresented: Binding(get: { pendingDeletion != nil },
                                        set: { if !$0 { pendingDeletion = nil } }),
                   presenting: pendingDeletion) { scope in
                Button(scope.confirmButton, role: .destructive) {
                    ConversationContinuity.delete(scope, confirmed: true, in: store)
                }
                Button("Cancel", role: .cancel) {}
            } message: { scope in
                Text(scope.confirmMessage)
            }
            // Picking another conversation out of the switcher is one of the taps that could have
            // walked a technician out of their job without saying so (Plan FO P1).
            .jobThreadQuestionAlert($pendingLeaveJob) { asked in
                if case .switchThread(let id) = asked.requested {
                    appState.activateConversationThread(id, confirmed: true)
                    dismiss()
                }
            }
        }
    }

    private var list: some View {
        let sections = ConversationContinuity.dateSections(threads)
        return List {
            ForEach(sections) { section in
                Section {
                    rows(section.threads)
                } header: {
                    Text(ConversationContinuity.title(for: section.bucket))
                } footer: {
                    if section.id == sections.last?.id {
                        Text("Picking a conversation makes it the one you're in — what you say next carries on from where it left off, with everything already said in context.")
                    }
                }
            }
        }
    }

    private func rows(_ threads: [ConversationThread]) -> some View {
        ForEach(threads) { thread in
            Button {
                resume(thread)
            } label: {
                row(thread)
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .trailing) {
                // The swipe opens confirmation. A destructive role can hide the row before deletion.
                Button("Delete") {
                    pendingDeletion = ConversationContinuity.deletionScope(forThread: thread)
                }
                .tint(.red)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(ConversationContinuity.spokenLabel(
                for: thread, activeThreadId: store.activeThreadId))
            .accessibilityHint("Double-tap to carry on with this conversation.")
            // A swipe leaves no mark in the accessibility tree, so delete is also a
            // named action — the only way to reach it without sight.
            .accessibilityActions {
                Button("Delete conversation") {
                    pendingDeletion = ConversationContinuity.deletionScope(forThread: thread)
                }
            }
        }
    }

    private func row(_ thread: ConversationThread) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(thread.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color(.label))
                    .lineLimit(1)
                Text(thread.updatedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if thread.id == store.activeThreadId {
                Text("Current")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }
        }
        .contentShape(Rectangle())
    }

    /// Switching is explicit and it is the two-step resume: the store learns where the next turn
    /// lands, and the model is handed that thread's history so the conversation actually
    /// continues rather than restarting inside an old transcript.
    private func resume(_ thread: ConversationThread) {
        if let question = appState.activateConversationThread(thread.id) {
            pendingLeaveJob = question
            return
        }
        dismiss()
    }
}

// MARK: - The app's side of the seam

extension AppState {
    /// Make `threadId` the thread the next turn appends to, with its history in the model's
    /// context. The Chat tab and the dock's conversation page both call this, so "resume" means
    /// one thing in the app rather than two similar things in two files.
    ///
    /// Plan FO P1: while a job owns the open conversation, opening a different one is a question
    /// rather than a silent switch. The question comes back for the caller to present; passing
    /// `confirmed` performs the switch and releases the job's hold on its thread. With no job
    /// running this is the two-step resume it always was.
    @discardableResult
    func activateConversationThread(_ threadId: String, confirmed: Bool = false) -> JobThreadQuestion? {
        guidedJobFlow.requestResume(threadId: threadId, confirmed: confirmed)
    }
}
