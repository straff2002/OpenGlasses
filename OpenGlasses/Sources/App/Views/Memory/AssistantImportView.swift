import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Memory → "Bring memory from another assistant" (Plan NZ P1): what it does, the request to copy
/// into the old assistant, a paste box, and an export: its .zip file or the folder it unpacked to.
/// A paste opens the review; an export opens "What's in your export" (P2), whose lines about the
/// wearer open the same review.
///
/// Everything is read on this phone: the paste is parsed in memory, and an export is read where
/// it is through its security-scoped URL, never copied into the app's container. Nothing is
/// written until the review's one button, and nothing of the paste or the export is kept after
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
    @State private var survey: PreparedExportSurvey?
    /// Set by the review's "Back to Memory", acted on once the sheet (or the survey) has gone.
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
                        chooseFile()
                    } label: {
                        Label(String(localized: "Choose the export file or folder",
                                     comment: "Bring memory from another assistant: the button that opens Files to choose a ChatGPT or Claude export, either its .zip file or the folder it unpacked to."),
                              systemImage: "doc.zipper")
                    }
                    .disabled(readingFile)
                    .accessibilityHint(Text("Opens Files to choose the .zip file from a ChatGPT or Claude export, or the folder it unpacked to.",
                                            comment: "Bring memory from another assistant: VoiceOver hint on the button 'Choose the export file or folder'. 'Files' is the iPhone app; 'ChatGPT' and 'Claude' are product names."))
                    .accessibilityIdentifier("assistantImport.chooseFile")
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
                    Text("Or use an export",
                         comment: "Bring memory from another assistant: heading of the section for a ChatGPT or Claude account export, after the sections about copying and pasting an answer.")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("ChatGPT: Settings › Data controls › Export data, then open the link it emails you.")
                        Text("Claude: Settings › Privacy › Export data, on the web or in the desktop app.")
                        Text("Choose the .zip file, or the folder if it has been unpacked. If you open the link on this iPhone, the download goes to Files.",
                             comment: "Bring memory from another assistant: under the button that chooses an export, after how to ask ChatGPT and Claude for one. 'The link' is the download link they email. 'Files' is the iPhone app.")
                    }
                }
            }
        }
        .navigationTitle("Bring memory")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear {
            availability = session.availability()
            // Back from the survey after its review kept something: on to Memory.
            if leaving != nil { finishIfLeaving() }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.zip, .folder],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { await read(.file(url)) }
            case .failure:
                fileProblem = .file(.unreadableFile)
            }
        }
        .navigationDestination(item: $survey) { survey in
            ExportSurveyView(prepared: survey, session: session) { importID in
                // Back off the survey first; this screen leaves once it is on top again
                // (`onAppear`). Dismissing it from under the survey left the survey showing.
                leaving = LeavingImport(importID: importID)
                self.survey = nil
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

    private func chooseFile() {
        fileProblem = nil
        #if DEBUG
        // Debug builds' UI test only: an invented export read in place of one chosen in Files.
        if let fixture = session.fixtureExport {
            Task { await read(.data(fixture)) }
            return
        }
        #endif
        choosingFile = true
    }

    private enum ExportSource: Sendable {
        case file(URL)
        case data(Data)
    }

    /// Reads the chosen zip or folder where it is, off the main thread, inside its security scope
    /// (a folder's covers what is in it), held until the reading is done, and opens "What's in your
    /// export" on it.
    private func read(_ source: ExportSource) async {
        availability = session.availability()
        guard availability == .available else { return }
        var scopedURL: URL?
        if case .file(let url) = source, url.startAccessingSecurityScopedResource() { scopedURL = url }
        defer { scopedURL?.stopAccessingSecurityScopedResource() }
        if case .file(let url) = source, AssistantImportProblem.isTooLarge(fileAt: url) {
            fileProblem = .fileTooLarge
            return
        }
        readingFile = true
        let now = Date()
        let calendar = Calendar.current
        let result = await Task.detached(priority: .userInitiated) {
            switch source {
            case .file(let url): return PreparedExportSurvey.read(fileAt: url, now: now, calendar: calendar)
            case .data(let data): return PreparedExportSurvey.read(data: data, now: now, calendar: calendar)
            }
        }.value
        readingFile = false
        switch result {
        case .failure(let problem):
            fileProblem = problem
        case .success(let prepared):
            fileProblem = nil
            survey = prepared
        }
    }

    /// After the review sheet or the survey has gone: back to the Memory screen, showing the import.
    private func finishIfLeaving() {
        // A review closed by a refusal at Keep shows that refusal here.
        availability = session.availability()
        guard let leaving else { return }
        self.leaving = nil
        onFinished(leaving.importID)
        dismiss()
    }
}
