import SwiftUI

/// The shared remote-action consent card (Plan BN P1): ONE surface for Plan N coding-agent
/// confirms, Plan BH gateway capture consent, and the assistant's own high-impact tool calls —
/// source-attributed, paired with the coordinator's spoken prompt and the voice yes/no path
/// (`ToolConfirmationCoordinator.resolveByVoice`).
struct RemoteActionConsentView: View {
    let pending: PendingToolConfirmation
    let respond: (Bool) -> Void
    /// Plan FE P1: what the wearer typed, for a question that wants words. Unused by an
    /// approve/deny card.
    var sendText: (String) -> Void = { _ in }
    /// "Choose another way…" on a card that offers one.
    var chooseAlternative: () -> Void = {}
    /// Yes, and don't ask about this again.
    var always: (StandingApprovalOption) -> Void = { _ in }

    @State private var draft: String = ""
    @FocusState private var editing: Bool

    var body: some View {
        if let card = pending.card { plainCard(card) } else { sharedCard }
    }

    /// The plain-language card (job report): what, for whom, where, a preview, and buttons that
    /// name the result. No tool name appears anywhere on it.
    private func plainCard(_ card: ApprovalCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(card.title, systemImage: "paperplane")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(card.lines, id: \.self) { line in
                Text(line).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            if !card.preview.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(card.preview, id: \.self) { Text($0).lineLimit(2) }
                }
                .font(.footnote).foregroundStyle(.secondary)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary.opacity(0.5)))
                .accessibilityLabel("Preview")
            }
            Button { respond(true) } label: { Text(card.primary).frame(maxWidth: .infinity) }
                .buttonStyle(.ogProminent)
                .accessibilityIdentifier("approval.primary")
            HStack(spacing: 12) {
                if let alternative = card.alternative {
                    Button { chooseAlternative() } label: { Text(alternative).frame(maxWidth: .infinity) }
                        .buttonStyle(.ogQuiet)
                        .accessibilityIdentifier("approval.alternative")
                }
                Button { respond(false) } label: { Text(card.decline).frame(maxWidth: .infinity) }
                    .buttonStyle(.ogQuiet)
                    .accessibilityIdentifier("approval.decline")
            }
            alwaysAllow
            hint.font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.quaternary))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.spoken)
    }

    private var sharedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(pending.question == nil ? "\(pending.source.line) wants:" : "\(pending.source.line) asks:", systemImage: sourceIcon)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            Text(pending.summary)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)

            if let detail = pending.detail {
                ScrollView {
                    Text(verbatim: detail)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary.opacity(0.5)))
                .accessibilityIdentifier("approval.detail")
            }

            if case .text(let prefill) = pending.reply {
                // The touch alternative for a free-text question: the wearer can send what was
                // heard, edit it first, or not send at all — without voice recognition working.
                TextField("Your answer", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .focused($editing)
                    .submitLabel(.send)
                    .accessibilityLabel("Your answer to the agent")
                    .onAppear { if draft.isEmpty { draft = prefill } }

                HStack(spacing: 12) {
                    Button {
                        respond(false)
                    } label: {
                        Text("Don't send").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ogQuiet)

                    Button {
                        sendText(draft)
                    } label: {
                        Text("Send").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ogProminent)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Group {
                    if pending.question == nil {
                        Text("Edit it if it came out wrong — only what's here is sent.")
                    } else {
                        Text("If Avenkin asked aloud, say your answer. Or type it here.")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            } else {
                HStack(spacing: 12) {
                    Button {
                        respond(false)
                    } label: {
                        Text("Deny").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ogQuiet)

                    Button(role: .destructive) {
                        respond(true)
                    } label: {
                        Text("Approve").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ogProminent)
                }

                alwaysAllow

                hint.font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.quaternary))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pending.question != nil
            ? "\(pending.source.line) asks: \(pending.summary). Type an answer, or don't send."
            : pending.reply.isText
            ? "\(pending.source.line) wants: \(pending.summary). Type an answer, or don't send."
            : "\(pending.source.line) wants: \(pending.summary). Approve or deny?")
    }

    /// Below the buttons, so the plain answer stays the easy one. Nothing for a lock or a door.
    @ViewBuilder private var alwaysAllow: some View {
        if pending.alwaysOptions.count == 1, let option = pending.alwaysOptions.first {
            Button { always(option) } label: {
                Text("Always allow: \(option.title)", comment: "A button. The value is what would be allowed, such as: messages to Mom.")
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.ogQuiet)
            .accessibilityIdentifier("approval.always")
        } else if !pending.alwaysOptions.isEmpty {
            Menu {
                ForEach(pending.alwaysOptions) { option in
                    Button { always(option) } label: { Text(verbatim: option.title) }
                }
            } label: {
                Text("Always allow…").frame(maxWidth: .infinity)
            }
            .buttonStyle(.ogQuiet)
            .accessibilityIdentifier("approval.always")
        }
    }

    @ViewBuilder private var hint: some View {
        if pending.alwaysOptions.isEmpty {
            Text("Say \"yes\" or \"no\", or tap.")
        } else if pending.alwaysOptions.contains(where: \.isWholeHome) {
            Text("Say \"yes\", \"no\", \"always\" or \"always for the whole home\", or tap.")
        } else {
            Text("Say \"yes\", \"no\" or \"always\", or tap.")
        }
    }

    private var sourceIcon: String {
        switch pending.source {
        case .assistant:   return "sparkles"
        case .codingAgent: return "hammer"
        case .gateway:     return "network"
        case .opsPeer:     return "building.2"
        case .agentAddress: return "person.wave.2"
        }
    }
}
