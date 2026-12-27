import SwiftUI

/// A single chat bubble — user (trailing, accent tint) or assistant (leading, neutral),
/// with markdown + code rendering via `MessageContentView`. A message from one of the wearer's own
/// agents is leading too, outlined and under the agent's name. Shared by the Chat tab thread
/// view and any other conversation surface.
struct MessageBubble: View {
    let message: ConversationMessage
    /// Edit-and-resend this (user) message; nil hides the action.
    var onEdit: (() -> Void)? = nil
    /// Regenerate this (assistant) reply; nil hides the action.
    var onRegenerate: (() -> Void)? = nil
    /// Report this (assistant) reply to support (Plan MH P1); nil hides the action. Only a surface
    /// that knows the reply's thread passes it, and never for a private conversation's turns.
    var onReport: (() -> Void)? = nil

    @Environment(\.appAccent) private var accent

    private var isUser: Bool { message.role == "user" }

    /// The report action, for an assistant reply only — never the wearer's own words, whatever a
    /// call site passes.
    private var reportAction: (() -> Void)? {
        guard message.role == "assistant" else { return nil }
        return onReport
    }

    /// Who said it, what was said, and whether a photo went with it — one VoiceOver line.
    private var spokenLabel: String {
        let content = message.content
        if message.isFromAgent { return "\(message.agentByline): \(content)" }
        let line: String
        switch (isUser, message.imageAttached) {
        case (true, false): line = String(localized: "You: \(content)")
        case (true, true): line = String(localized: "You: \(content). Photo attached")
        case (false, false): line = String(localized: "AI: \(content)")
        case (false, true): line = String(localized: "AI: \(content). Photo attached")
        }
        // Plan LA §6: a reply that was not spoken says so.
        guard !isUser, message.isEndedQuietly else { return line }
        return line + ". " + String(localized: "Ended with the done tone")
    }
    /// The sources this answer named. Machine-attached by the retriever and repeated by the model,
    /// so they point at real pages — which is what makes them safe to make tappable (Plan EK P3).
    private var citations: [Citation] {
        message.role == "assistant" ? CitationLineParser.parse(message.content) : []
    }
    private var bubbleColor: Color {
        isUser ? accent.opacity(0.18) : OGTheme.card
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            bubble
            // What this reply's turn held and did not run, by name (a Shortcut held while away).
            if !isUser, !message.held.isEmpty {
                HeldActionsView(held: HeldActionNote.cleaned(message.held))
                    .padding(.trailing, 48)
            }
            // Plan KZ: the web pages this reply rests on, and Google's Search Suggestions — outside
            // the bubble's combined VoiceOver element, so each stays its own control.
            let attachments = ReplyAttachments(message: message)
            if !attachments.isEmpty {
                ReplyAttachmentsView(attachments: attachments)
                    .padding(.trailing, 48)
            }
        }
    }

    private var bubble: some View {
        HStack {
            if isUser { Spacer(minLength: 48) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                if message.imageAttached {
                    Label("Photo attached", systemImage: "camera.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if message.isFromAgent {
                    Text(verbatim: message.agentByline)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                content
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(bubbleColor, in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        if message.isFromAgent {
                            RoundedRectangle(cornerRadius: 16).strokeBorder(Color.secondary.opacity(0.5))
                        }
                    }
                    .contextMenu { contextActions }

                CitationChipsView(citations: citations)

                HStack(spacing: 4) {
                    Text(message.timestamp, style: .time)
                    // Plan LA §6: the reply ended with the done tone instead of being spoken.
                    if !isUser, message.isEndedQuietly {
                        Image(systemName: "checkmark.circle")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if !isUser { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenLabel)
        // Named here as well as in the context menu, so VoiceOver lists it among the bubble's
        // actions and it can be reached without the long press.
        .accessibilityActions {
            if let reportAction {
                Button(Self.reportLabel, action: reportAction)
            }
        }
    }

    /// An agent's words are drawn as they came: no markdown, so a link cannot hide where it goes.
    @ViewBuilder
    private var content: some View {
        if message.isFromAgent {
            Text(verbatim: message.content)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            MessageContentView(text: message.content)
        }
    }

    private static let reportLabel = String(localized: "Report this reply")

    @ViewBuilder
    private var contextActions: some View {
        Button {
            UIPasteboard.general.string = message.content
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        if let onEdit {
            Button(action: onEdit) { Label("Edit & resend", systemImage: "pencil") }
        }
        if let onRegenerate {
            Button(action: onRegenerate) { Label("Regenerate", systemImage: "arrow.clockwise") }
        }
        if let reportAction {
            Divider()
            Button(action: reportAction) {
                Label(Self.reportLabel, systemImage: "exclamationmark.bubble")
            }
            .accessibilityHint("Opens a support report with this question and reply. Nothing is sent until you send it.")
        }
    }
}

/// The actions a reply's turn held and did not run, named, under the reply — so a Shortcut held
/// while the wearer was away is on screen, not only in a line spoken to an empty room.
private struct HeldActionsView: View {
    let held: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(HeldActionNote.screenHeading, systemImage: "hand.raised")
                .font(.caption.weight(.semibold))
            ForEach(held, id: \.self) { item in
                Text(item)
                    .font(.caption)
            }
            Text(HeldActionNote.screenHint)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(OGTheme.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HeldActionNote.spokenLabel(held))
    }
}
