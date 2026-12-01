import SwiftUI

/// Send a Report (Plan NO §1): what to send, who it goes to, what's in it, the buttons, then the
/// whole file. `ReportScreenModel` decides everything; this only draws it.
struct ReportScreen: View {
    @StateObject private var model: ReportScreenModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    init(request: ReportScreenRequest, appState: AppState) {
        _model = StateObject(wrappedValue: ReportScreenModel(
            request: request, seams: appState.reportSeams(for: request), files: .report))
    }

    #if DEBUG
    /// For the UI tests' made-up reports.
    init(fixture: ReportScreenModel) {
        _model = StateObject(wrappedValue: fixture)
    }
    #endif

    var body: some View {
        NavigationStack {
            // Not `OGScrollPage`: its stack is eager, and the file is drawn a line at a time.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ReportScreenTop(model: model)
                    if let report = model.report {
                        ReportPreviewHeading(kind: report.contents.kind)
                        previewCap(top: true)
                        rows(of: report)
                        previewCap(top: false)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 44)
            }
            .background(OGTheme.canvas.ignoresSafeArea())
            .navigationTitle("Send a Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("report.done")
                }
            }
        }
        .tint(accent)
        .sheet(item: $model.sheet, onDismiss: { model.sheetDismissed() }) { sheet in
            ReportSheetContent(sheet: sheet, model: model)
        }
        .task { model.start() }
        .onDisappear { model.close() }
        .onReceive(NotificationCenter.default.publisher(for: .turnRecordsDeleted)) { _ in
            model.turnRecordsWereDeleted()
        }
        .onReceive(NotificationCenter.default.publisher(for: .reportsMustClose)) { _ in
            model.close()
            dismiss()
        }
    }

    /// The file, one row per line. Up to about 28,000, so only the ones on screen are made. Blank
    /// lines are kept on screen and skipped by VoiceOver.
    private func rows(of report: SendableReport) -> some View {
        ForEach(report.rows.indices, id: \.self) { index in
            ReportPreviewRow(text: report.rows[index])
        }
    }

    /// The rounded top or bottom of the preview card, which is drawn a line at a time.
    private func previewCap(top: Bool) -> some View {
        UnevenRoundedRectangle(
            topLeadingRadius: top ? 22 : 0, bottomLeadingRadius: top ? 0 : 22,
            bottomTrailingRadius: top ? 0 : 22, topTrailingRadius: top ? 22 : 0,
            style: .continuous
        )
        .fill(OGTheme.card)
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// What opens over the screen.
private struct ReportSheetContent: View {
    let sheet: ReportScreenModel.Sheet
    let model: ReportScreenModel

    var body: some View {
        switch sheet {
        case .mail(let email):
            ReportScreenMail(email: email) { outcome in model.mailEnded(email.id, outcome) }
                .ignoresSafeArea()
        case .share(let file):
            ReportScreenShareSheet(file: file, onTaken: { model.fileWasTaken(file.id) },
                                   onFinish: { outcome in model.fileEnded(file.id, outcome) })
        case .save(let file):
            ReportScreenSavePicker(file: file) { outcome in model.fileEnded(file.id, outcome) }
                .ignoresSafeArea()
                // It has its own Cancel, which says how it ended. A swipe wouldn't.
                .interactiveDismissDisabled()
        }
    }
}

// MARK: - Above the file

/// Everything above the file, in reading order.
private struct ReportScreenTop: View {
    @ObservedObject var model: ReportScreenModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let reason = model.request.reason {
                OGNotice(text: reason, systemImage: "exclamationmark.bubble")
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("report.reason")
            }
            if let selection = model.selection {
                ReportContentsChoice(model: model, selection: selection)
                ReportRecipientChoice(model: model, selection: selection)
            }
            if let notice = model.notice {
                ReportMessage(message: notice)
                    .accessibilityIdentifier("report.notice")
            }
            ReportResult(model: model)
        }
        .padding(.bottom, 22)
    }
}

private struct ReportMessage: View {
    let message: ReportScreenModel.Message

    private var kind: OGStatusLabel.Kind {
        switch message.kind {
        case .ok: return .ok
        case .warn: return .warn
        case .error: return .error
        }
    }

    var body: some View {
        OGStatusLabel(message.text, kind: kind)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: message.text))
    }
}

/// A sentence under a card.
private struct ReportNote: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.footnote)
            .foregroundStyle(OGTheme.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
    }
}

/// One choice of several. The tick is for people who can see it; VoiceOver says *selected*.
private struct ReportChoiceRow: View {
    let title: String
    var detail: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: OGMetrics.rowSpacing) {
                words
                OGSelectionCheck(isSelected)
            }
            .padding(.horizontal, OGMetrics.rowHorizontalPadding)
            .padding(.vertical, 12)
            .frame(minHeight: OGMetrics.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(verbatim: detail)
                    .font(.footnote)
                    .foregroundStyle(OGTheme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ReportRowDivider: View {
    var body: some View {
        Divider().padding(.leading, OGMetrics.rowHorizontalPadding)
    }
}

/// A line that's only there to be read, such as the one day a report can be about.
private struct ReportFixedRow: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: OGMetrics.minTouchTarget, alignment: .leading)
            .padding(.horizontal, OGMetrics.rowHorizontalPadding)
            .padding(.vertical, 4)
    }
}

// MARK: - What to send

private struct ReportContentsChoice: View {
    @ObservedObject var model: ReportScreenModel
    let selection: ReportSelection

    private var kind: ReportContents.Kind { selection.contents.kind }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            OGSection(header: "What to send") { choices }
            ReportNote(text: ReportWording.includes(kind))
            ReportNote(text: kind == .technical ? ReportWording.customNames : ReportWording.fullReport)
        }
        ReportScopeChoice(model: model, selection: selection)
    }

    @ViewBuilder
    private var choices: some View {
        if model.kinds.count > 1 {
            ForEach(Array(model.kinds.enumerated()), id: \.offset) { index, choice in
                if index > 0 { ReportRowDivider() }
                ReportChoiceRow(title: name(of: choice), isSelected: choice == kind) {
                    Task { await model.chooseContents(choice) }
                }
                .accessibilityIdentifier("report.choice.\(choice)")
            }
        } else {
            ReportFixedRow(text: name(of: kind))
        }
    }

    private func name(of kind: ReportContents.Kind) -> String {
        ReportWording.name(of: kind, from: model.request.entry.kind)
    }
}

/// How far back, which day or which job, where there's anything to say about it.
private struct ReportScopeChoice: View {
    @ObservedObject var model: ReportScreenModel
    let selection: ReportSelection

    var body: some View {
        switch selection.contents {
        case .technical(let period):
            if !model.periods.isEmpty { when(period) }
        case .day(let day, _):
            VStack(alignment: .leading, spacing: 6) {
                OGSection { dayRows(day) }
                if model.otherConversations != nil {
                    ReportNote(text: ReportWording.otherConversationsNote)
                }
            }
        case .job(let sessionId):
            if !model.jobs.isEmpty { jobRow(sessionId) }
        case .reply, .conversation:
            EmptyView()
        }
    }

    private func when(_ period: TechnicalPeriod) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: ReportWording.when)
                .textCase(.uppercase)
                .font(.footnote)
                .foregroundStyle(OGTheme.secondaryLabel)
                .padding(.horizontal, 20)
                .accessibilityLabel(Text(verbatim: ReportWording.when))
                .accessibilityAddTraits(.isHeader)
            OGSection {
                ForEach(Array(model.periods.enumerated()), id: \.offset) { index, choice in
                    if index > 0 { ReportRowDivider() }
                    ReportChoiceRow(title: choice == .allKept ? ReportWording.allKept : ReportWording.lastDay,
                                    isSelected: choice == period) { model.choosePeriod(choice) }
                }
            }
            ReportNote(text: ReportWording.whenNote)
        }
    }

    @ViewBuilder
    private func dayRows(_ day: Date) -> some View {
        if model.days.isEmpty {
            ReportFixedRow(text: day.formatted(date: .complete, time: .omitted))
        } else {
            dayMenu(day)
        }
        if let isOn = model.otherConversations {
            ReportRowDivider()
            Toggle(isOn: Binding(get: { isOn }, set: { model.includeOtherConversations($0) })) {
                Text(verbatim: ReportWording.otherConversations)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, OGMetrics.rowHorizontalPadding)
            .padding(.vertical, 10)
            .accessibilityIdentifier("report.otherConversations")
        }
    }

    /// The days with something on them, and today. Read after the unlock, when *A day* was chosen.
    private func dayMenu(_ day: Date) -> some View {
        Menu {
            ForEach(model.days) { entry in
                Button(Self.title(of: entry)) { model.chooseDay(entry.day) }
            }
        } label: {
            OGRow(day.formatted(date: .complete, time: .omitted), icon: "calendar",
                  subtitle: String(localized: "Choose another day"))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("report.day")
    }

    private static func title(of entry: JobTranscriptExport.Day) -> String {
        let date = entry.day.formatted(date: .abbreviated, time: .omitted)
        return entry.summary.isEmpty ? date : date + " — " + entry.summary
    }

    private func jobRow(_ sessionId: String) -> some View {
        let job = model.jobs.first { $0.id == sessionId }
        return OGSection {
            NavigationLink {
                ReportJobPicker(jobs: model.jobs, selected: sessionId) { model.chooseJob($0) }
            } label: {
                OGRow(job?.title ?? JobTabModel.noJobNumber, icon: "wrench.and.screwdriver",
                      subtitle: job?.detail)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("report.job")
        }
    }
}

/// The finished jobs, newest first, with a search, as the Jobs list has them.
private struct ReportJobPicker: View {
    let jobs: [ReportJobChoice]
    let selected: String
    let choose: (String) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private var shown: [ReportJobChoice] {
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return needle.isEmpty ? jobs : jobs.filter { $0.searchKey.contains(needle) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                SearchHelpLine("Search by job number, vault or machine", query: search)
                    .padding(.horizontal, OGMetrics.rowHorizontalPadding)
                    .padding(.bottom, 12)
                ForEach(shown) { job in
                    ReportChoiceRow(title: job.title, detail: job.detail, isSelected: job.id == selected) {
                        choose(job.id)
                        dismiss()
                    }
                    .background(OGTheme.card)
                    ReportRowDivider()
                }
            }
            .padding(.vertical, 8)
        }
        .background(OGTheme.canvas.ignoresSafeArea())
        .navigationTitle("Choose a job")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search)
    }
}

// MARK: - Send to

private struct ReportRecipientChoice: View {
    @ObservedObject var model: ReportScreenModel
    let selection: ReportSelection

    var body: some View {
        if let reason = selection.withoutAddress {
            VStack(alignment: .leading, spacing: 6) {
                OGSection(header: "Send to") {
                    OGStatusLabel(ReportWording.withoutAddress(reason), kind: .warn,
                                  systemImage: "envelope.badge")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("report.noAddress")
                }
            }
        } else {
            OGSection(header: "Send to") { recipients }
        }
    }

    @ViewBuilder
    private var recipients: some View {
        if selection.recipients.count > 1 {
            ForEach(Array(selection.recipients.enumerated()), id: \.offset) { index, recipient in
                if index > 0 { ReportRowDivider() }
                ReportChoiceRow(title: words(for: recipient), isSelected: recipient == selection.recipient) {
                    model.chooseRecipient(recipient)
                }
                .accessibilityIdentifier("report.recipient.\(index)")
            }
        } else if let recipient = selection.recipient {
            ReportFixedRow(text: words(for: recipient))
                .accessibilityIdentifier("report.recipient")
        }
    }

    private func words(for recipient: ReportRecipient) -> String {
        ReportWording.recipient(recipient, contents: selection.contents.kind, policy: model.policy)
    }
}

// MARK: - What's in it, and the buttons

private struct ReportResult: View {
    @ObservedObject var model: ReportScreenModel

    var body: some View {
        switch model.outcome {
        case .success(let report)?:
            ReportWhatsInIt(report: report)
            ReportActions(model: model, report: report)
        case .failure(let problem)?:
            ReportProblemView(model: model, problem: problem)
        case nil:
            ProgressView("Making the report…")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        }
    }
}

private struct ReportProblemView: View {
    let model: ReportScreenModel
    let problem: ReportScreenModel.Problem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            OGStatusLabel(problem.text, kind: problem == .locked ? .warn : .error)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("report.problem")
            if problem == .locked {
                Button("Unlock") { model.tryAgain() }
                    .buttonStyle(.ogProminent)
                    .accessibilityIdentifier("report.unlock")
            }
        }
    }
}

private struct ReportWhatsInIt: View {
    let report: SendableReport

    var body: some View {
        OGSection(header: "What's in it") {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: ReportSummary.text(report))
                    .font(.callout)
                    .accessibilityIdentifier("report.summary")
                Text(verbatim: ReportWording.masking(report.masked))
                    .font(.footnote)
                    .foregroundStyle(OGTheme.secondaryLabel)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }
}

private struct ReportActions: View {
    @ObservedObject var model: ReportScreenModel
    let report: SendableReport

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.canEmail { email }
            if let status = model.status {
                ReportMessage(message: status)
                    .accessibilityIdentifier("report.status")
            }
            OGSection { otherWays }
        }
    }

    private var email: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { model.email() } label: {
                Label("Email Report", systemImage: "envelope")
            }
            .buttonStyle(.ogProminent)
            .accessibilityIdentifier("report.email")
            ReportNote(text: ReportWording.emailNote(addresses: report.addresses))
        }
    }

    @ViewBuilder
    private var otherWays: some View {
        ReportActionRow(title: String(localized: "Share…"), icon: "square.and.arrow.up",
                        note: ReportWording.shareNote) { model.share() }
            .accessibilityIdentifier("report.share")
        if model.canSave {
            OGDivider()
            ReportActionRow(title: String(localized: "Save to Files…"), icon: "folder",
                            note: ReportWording.saveNote) { model.save() }
                .accessibilityIdentifier("report.save")
        }
        if model.canCopy {
            OGDivider()
            ReportActionRow(title: String(localized: "Copy"), icon: "doc.on.doc", note: nil) { model.copy() }
                .accessibilityIdentifier("report.copy")
        }
    }
}

private struct ReportActionRow: View {
    let title: String
    let icon: String
    let note: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            OGRow(title, icon: icon, mutedIcon: true, subtitle: note, showsChevron: false) { EmptyView() }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The file

private struct ReportPreviewHeading: View {
    let kind: ReportContents.Kind

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The report")
                .textCase(.uppercase)
                .font(.footnote)
                .foregroundStyle(OGTheme.secondaryLabel)
                .padding(.horizontal, 20)
                .accessibilityLabel(Text("The report"))
                .accessibilityAddTraits(.isHeader)
            ReportNote(text: ReportWording.preview(kind))
        }
        .padding(.bottom, 6)
    }
}

private struct ReportPreviewRow: View {
    let text: String

    var body: some View {
        Text(verbatim: text.isEmpty ? " " : text)
            .font(.caption.monospaced())
            .foregroundStyle(OGTheme.secondaryLabel)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .background(OGTheme.card)
            .accessibilityHidden(text.isEmpty)
    }
}
