import SwiftUI

/// A paste or an export, read and reviewed, not yet kept (Plan NZ P1). Held only in the import
/// screen's state.
struct PreparedAssistantImport: Identifiable {
    enum Origin: Equatable {
        case paste
        /// An export, and how many conversations it held (never brought in).
        case export(ExportArchiveReader.Kind, conversations: Int?)
    }

    let id = UUID()
    let review: ImportReview
    let origin: Origin
    /// Lines past the most one import takes.
    let leftOut: Int
}

/// Every fact found, before anything is written (Plan NZ P1, modelled on the stock spreadsheet
/// review). Rows are grouped by what would happen to them: new (ticked), private and yours to
/// choose (unticked, kept on this phone only), already known, forgotten, and not kept with the
/// reason. One button keeps the ticked rows that fit, and says how many first.
struct AssistantImportReviewSheet: View {
    let prepared: PreparedAssistantImport
    let session: AssistantImportSession
    /// "Back to Memory": the import's id when it wrote something, else nil.
    let onDone: (String?) -> Void

    @State private var ticked: Set<ImportReview.Row.ID>
    @State private var outcome: Outcome?
    @Environment(\.dismiss) private var dismiss

    private struct Outcome {
        let importID: String
        let counts: ImportApplier.Counts
    }

    init(prepared: PreparedAssistantImport, session: AssistantImportSession,
         onDone: @escaping (String?) -> Void) {
        self.prepared = prepared
        self.session = session
        self.onDone = onDone
        _ticked = State(initialValue: prepared.review.defaultTicks)
    }

    private var review: ImportReview { prepared.review }

    var body: some View {
        NavigationStack {
            Group {
                if let outcome {
                    resultList(outcome)
                } else {
                    reviewList
                }
            }
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if outcome == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(outcome != nil)
    }

    // MARK: - Review

    private var reviewList: some View {
        let budget = review.budget(ticked: ticked)
        return List {
            Section {
                Text(verbatim: AssistantImportWording.countLine(keeping: budget.fitting, notFitting: budget.notFitting))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("assistantImport.countLine")
                if case .export(_, let conversations?) = prepared.origin, conversations > 0 {
                    Text(verbatim: AssistantImportWording.conversationsLine(conversations))
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if prepared.leftOut > 0 {
                    Text(verbatim: Self.leftOutLine(prepared.leftOut))
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    keep()
                } label: {
                    Text(verbatim: AssistantImportWording.keepButton(budget.fitting))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ogProminent)
                .disabled(budget.fitting == 0)
                .accessibilityHint(Text("Writes the ticked facts to memory. You can remove them all again from the Memory screen."))
                .accessibilityIdentifier("assistantImport.keep")
            }

            tickSection(rows(.new), header: Text("New"),
                        footer: Text("Ticked facts are kept. Untick any you don't want."))
            tickSection(rows(.privateYoursToChoose), header: Text("Private — yours to choose"),
                        footer: Text("Health, money and other private details about you. Tick one to keep it. It stays on this phone and is never sent."))
            plainSection(rows(.alreadyKnown), header: Text("Already known"),
                         footer: Text("Memory already holds these."))
            plainSection(rows(.forgotten), header: Text("You asked me to forget this"),
                         footer: Text("You asked for these to be forgotten, so an import doesn't bring them back."))
            notKeptSection
        }
        .ogFormStyle()
    }

    private func rows(_ state: ImportReview.State) -> [ImportReview.Row] {
        review.rows.filter { $0.state == state }
    }

    private var notKeptRows: [ImportReview.Row] {
        review.rows.filter { if case .notKept = $0.state { return true } else { return false } }
    }

    @ViewBuilder
    private func tickSection(_ rows: [ImportReview.Row], header: Text, footer: Text) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    Toggle(isOn: tick(row)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: row.value)
                                .fixedSize(horizontal: false, vertical: true)
                            if row.keptLocalOnlyWhenTicked {
                                Text("Stays on this phone.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityHint(row.keptLocalOnlyWhenTicked
                        ? Text("Kept on this phone only when ticked.")
                        : Text("Kept when ticked."))
                    .accessibilityIdentifier("assistantImport.row")
                }
            } header: {
                header
            } footer: {
                footer
            }
        }
    }

    @ViewBuilder
    private func plainSection(_ rows: [ImportReview.Row], header: Text, footer: Text) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    Text(verbatim: row.value)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                header
            } footer: {
                footer
            }
        }
    }

    @ViewBuilder
    private var notKeptSection: some View {
        let rows = notKeptRows
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.value)
                            .fixedSize(horizontal: false, vertical: true)
                        if case .notKept(let category) = row.state {
                            Text(verbatim: AssistantImportWording.notKeptReason(category))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Not kept")
            }
        }
    }

    private func tick(_ row: ImportReview.Row) -> Binding<Bool> {
        Binding(get: { ticked.contains(row.id) },
                set: { on in if on { ticked.insert(row.id) } else { ticked.remove(row.id) } })
    }

    private static func leftOutLine(_ count: Int) -> String {
        String(localized: "\(count) more lines weren't read. One import takes at most \(ImportCandidate.maximumPerImport).",
               comment: "Import review: lines past the most one import reads were left out. The first number is how many; the second is the most one import takes.")
    }

    // MARK: - Keep and result

    private func keep() {
        // Asked again at the button: a profile or a setting may have changed while reviewing.
        guard session.availability() == .available else {
            dismiss()
            return
        }
        let kept = session.keep(review, ticked: ticked)
        outcome = Outcome(importID: kept.importID, counts: kept.counts)
    }

    private func resultList(_ outcome: Outcome) -> some View {
        List {
            Section {
                ForEach(Array(AssistantImportWording.resultLines(outcome.counts).enumerated()), id: \.offset) { line in
                    Text(verbatim: line.element)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("assistantImport.result")
            Section {
                Button {
                    onDone(outcome.counts.written > 0 ? outcome.importID : nil)
                } label: {
                    Text("Back to Memory")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ogProminent)
                .accessibilityIdentifier("assistantImport.back")
            } footer: {
                if outcome.counts.written > 0 {
                    Text("Memory shows this import on its own. You can remove all of it there.")
                }
            }
        }
        .ogFormStyle()
    }
}
