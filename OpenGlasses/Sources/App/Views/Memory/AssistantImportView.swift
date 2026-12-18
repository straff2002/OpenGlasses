import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Memory → "Bring memory from another assistant" (Plan NZ P1): what it does, the request to copy
/// into the old assistant, a paste box, and an export file. Both inputs open the same review.
///
/// Everything is read on this phone: the paste is parsed in memory, and an export is read where
/// it is through its security-scoped URL, never copied into the app's container. Nothing is
/// written until the review's one button, and nothing of the paste or the file is kept after
/// this screen closes.
struct AssistantImportView: View {
    let session: AssistantImportSession
    /// After "Back to Memory": the import's id when it wrote something, else nil.
    let onFinished: (String?) -> Void

    @State private var paste: String
    @State private var availability: AssistantImportAvailability = .available
    @State private var pasteProblem: AssistantImportProblem?
    @State private var fileProblem: AssistantImportProblem?
    @State private var choosingFile = false
    @State private var readingFile = false
    @State private var copied = false
    @State private var prepared: PreparedAssistantImport?
    /// Set by the review's "Back to Memory", acted on once the sheet has gone.
    @State private var leaving: LeavingImport?
    @Environment(\.dismiss) private var dismiss

    private struct LeavingImport { let importID: String? }

    init(session: AssistantImportSession, onFinished: @escaping (String?) -> Void) {
        self.session = session
        self.onFinished = onFinished
        _paste = State(initialValue: session.initialPaste)
    }

    var body: some View {
        Form {
            if let refusal = availability.refusal {
                Section {
                    OGNotice(text: refusal.sentence, systemImage: "hand.raised")
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .accessibilityIdentifier("assistantImport.refusal")
                }
            } else {
                Section {
                    Text("Bring what another assistant knows about you. It's read on this iPhone and nothing is sent. You see each fact first, and nothing is kept until you choose.")
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section {
                    Text(verbatim: AssistantImportWording.request)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = AssistantImportWording.request
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy the request",
                              systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityHint("Copies the request, to paste into your old assistant.")
                    .accessibilityIdentifier("assistantImport.copy")
                } header: {
                    Text("Ask your old assistant")
                } footer: {
                    Text("Paste the request into ChatGPT, Claude or any assistant you used, then copy its whole answer. For ChatGPT this is the way that works, because its export has no list of what it remembers.")
                }

                Section {
                    TextEditor(text: $paste)
                        .frame(minHeight: 140)
                        .accessibilityLabel("Your old assistant's answer")
                        .accessibilityIdentifier("assistantImport.paste")
                    if let pasteProblem {
                        Text(verbatim: pasteProblem.sentence)
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("assistantImport.pasteProblem")
                    }
                    Button("Review") { reviewPaste() }
                        .accessibilityHint("Shows each fact found in the answer. Nothing is kept yet.")
                        .accessibilityIdentifier("assistantImport.review")
                } header: {
                    Text("Paste its answer")
                }

                Section {
                    Button {
                        fileProblem = nil
                        choosingFile = true
                    } label: {
                        Label("Choose an export file", systemImage: "doc.zipper")
                    }
                    .disabled(readingFile)
                    .accessibilityHint("Opens Files to choose the .zip file from a ChatGPT or Claude export.")
                    if readingFile {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Reading the export…")
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let fileProblem {
                        Text(verbatim: fileProblem.sentence)
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text("Or use an export file")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("ChatGPT: Settings › Data controls › Export data, then open the link it emails you.")
                        Text("Claude: Settings › Privacy › Export data, on the web or in the desktop app.")
                    }
                }
            }
        }
        .navigationTitle("Bring memory")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear { availability = session.availability() }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.zip],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { await read(url) }
            case .failure:
                fileProblem = .file(.unreadableFile)
            }
        }
        .sheet(item: $prepared, onDismiss: finishIfLeaving) { prepared in
            AssistantImportReviewSheet(prepared: prepared, session: session) { importID in
                leaving = LeavingImport(importID: importID)
                self.prepared = nil
            }
        }
    }

    // MARK: - Inputs

    private func reviewPaste() {
        availability = session.availability()
        guard availability == .available else { return }
        let parsed = PastedMemoryParser.parse(paste)
        if let problem = AssistantImportProblem.paste(paste, parsed: parsed) {
            pasteProblem = problem
            return
        }
        pasteProblem = nil
        prepared = PreparedAssistantImport(review: session.review(parsed.candidates), origin: .paste,
                                           leftOut: parsed.leftOut)
    }

    /// Reads the chosen export where it is, off the main thread, inside its security scope.
    private func read(_ url: URL) async {
        availability = session.availability()
        guard availability == .available else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           Int64(size) > AssistantImportProblem.maximumFileBytes {
            fileProblem = .fileTooLarge
            return
        }
        readingFile = true
        let result = await Task.detached(priority: .userInitiated) {
            ExportArchiveReader.read(fileAt: url)
        }.value
        readingFile = false
        if let problem = AssistantImportProblem.reading(result) {
            fileProblem = problem
            return
        }
        guard case .success(let reading) = result else { return }
        fileProblem = nil
        prepared = PreparedAssistantImport(review: session.review(reading.candidates),
                                           origin: .export(reading.kind, conversations: reading.conversationCount),
                                           leftOut: reading.leftOut)
    }

    /// After the review sheet has gone: back to the Memory screen, showing the import.
    private func finishIfLeaving() {
        // A review closed by a refusal at Keep shows that refusal here.
        availability = session.availability()
        guard let leaving else { return }
        self.leaving = nil
        onFinished(leaving.importID)
        dismiss()
    }
}
