import SwiftUI

/// The offer after a failed AI turn or a crash: one line, *Send a Report* or dismiss. Drawn over the top of every tab, so
/// the person does not have to go looking for a report page when something has just gone wrong.
struct SupportPromptBanner: View {
    let prompt: SupportPrompt
    let onSend: () -> Void
    let onDismiss: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.bubble")
                .font(.body.weight(.semibold))
                .foregroundStyle(OGTheme.warnLabel)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if prompt.crashNoteID != nil {
                    // After a crash (Plan MB): the reason is the whole offer, already worded.
                    Text(verbatim: prompt.reason)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("That didn't work")
                        .font(.subheadline.weight(.semibold))
                    Text(verbatim: "\(prompt.at.formatted(date: .omitted, time: .shortened)) — \(prompt.reason).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Button(action: onSend) {
                Text(verbatim: ReportWording.bannerButton)
                    .frame(minHeight: 30)
            }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .accessibilityHint("Shows everything the report would contain. Nothing is sent until you send it.")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .frame(width: OGMetrics.minTouchTarget, height: OGMetrics.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
    }
}

/// Where "Report this reply" opens the report screen (Plan MH P1, Plan NO): on the view that showed
/// the reply, so it comes up over a conversation that is itself in a sheet or pushed page.
struct ReplyReportSheetHost: ViewModifier {
    @Binding var request: ReportScreenRequest?
    @EnvironmentObject private var appState: AppState

    func body(content: Content) -> some View {
        content.sheet(item: $request) { request in
            ReportScreen(request: request, appState: appState)
        }
    }
}

extension View {
    /// Present the report screen on one reply, from this view.
    func replyReportSheet(_ request: Binding<ReportScreenRequest?>) -> some View {
        modifier(ReplyReportSheetHost(request: request))
    }
}
