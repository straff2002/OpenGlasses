import SwiftUI

/// Settings → Everyday → Memory: every fact Avenkin keeps about the wearer, grouped the way
/// people think about them, each with where it came from, Correct and Forget.
struct MemoryView: View {
    @StateObject private var model: MemoryScreenModel

    init(model: @autoclosure @escaping () -> MemoryScreenModel) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        Form {
            if !model.statusMessages.isEmpty {
                Section {
                    // Keyed by position: two unreadable sources can word the same message, and a repeated id
                    // in a Form crashes UIKit's list update.
                    ForEach(Array(model.statusMessages.enumerated()), id: \.offset) { _, message in
                        OGNotice(text: message, systemImage: "lock")
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    }
                }
                .uniqueRowsCheck(model.statusMessages)
            }

            if model.showsSensitiveReviewPrompt {
                Section {
                    Button {
                        model.startSensitiveReview()
                    } label: {
                        Label(MemoryScreenModel.sensitiveReviewPrompt(count: model.sensitiveReviewCount),
                              systemImage: "eye.trianglebadge.exclamationmark")
                    }
                }
            }

            if model.showingSensitiveOnly {
                Section {
                    Button("Show everything") { model.finishSensitiveReview() }
                } footer: {
                    Text("These were saved before Avenkin stopped keeping card numbers and other people's private details. Nothing has been changed — forget the ones you don't want kept.")
                }
            }

            if model.showsEmptyState {
                ContentUnavailableView {
                    Label("Nothing saved yet", systemImage: "brain.head.profile")
                } description: {
                    Text("Say \u{201C}remember that…\u{201D} and Avenkin will keep it here, where you can correct or forget it.")
                }
            } else if model.sections.isEmpty {
                ContentUnavailableView.search(text: model.query)
            }

            ForEach(model.sections) { section in
                if section.group == .unfinished {
                    // Goals are the wearer's own list, not remembered facts, so they are not rows
                    // here — but "unfinished things" is where someone looks for them (Plan IW P2).
                    Section {
                        goalsLink
                        rows(section.facts)
                    } header: {
                        Text(verbatim: MemoryScreenModel.title(for: section.group))
                    }
                } else if section.collapsedByDefault {
                    Section {
                        DisclosureGroup(isExpanded: section.group == .conversations
                                        ? $model.conversationsExpanded : $model.healthExpanded) {
                            rows(section.facts)
                        } label: {
                            Text(verbatim: "\(MemoryScreenModel.title(for: section.group)) (\(section.facts.count))")
                        }
                    }
                } else {
                    Section {
                        rows(section.facts)
                    } header: {
                        Text(verbatim: MemoryScreenModel.title(for: section.group))
                    }
                }
            }

            if model.query.isEmpty, !model.sections.contains(where: { $0.group == .unfinished }) {
                Section {
                    goalsLink
                } header: {
                    Text(verbatim: MemoryScreenModel.title(for: .unfinished))
                }
            }

            Section {
                EmptyView()
            } footer: {
                Text("Stored on this iPhone. Forgetting removes a fact from every place Avenkin keeps it and says where a copy may remain. Conversations are kept separately in History.")
            }
        }
        .navigationTitle("Memory")
        .searchable(text: $model.query, prompt: Text("Search memory"))
        .ogFormStyle()
        .onAppear { model.reload() }
        .refreshable { model.reload() }
        .sheet(item: Binding(get: { model.pendingForget.map(ForgetSheetItem.init) },
                             set: { if $0 == nil { model.cancelForget() } })) { item in
            MemoryForgetSheet(plan: item.plan, removeNoteLines: $model.removeNoteLines,
                              onCancel: { model.cancelForget() },
                              onConfirm: { Task { await model.confirmForget() } })
        }
        .alert(model.lastForget?.verified == false ? Text("Not forgotten") : Text("Forgotten"),
               isPresented: Binding(get: { model.lastForget != nil },
                                    set: { if !$0 { model.lastForget = nil } }),
               presenting: model.lastForget) { result in
            if result.conversationThreadID != nil {
                Button("Delete that conversation", role: .destructive) {
                    Task { await model.deleteOriginatingConversation() }
                }
                Button("Keep the conversation", role: .cancel) { model.lastForget = nil }
            } else {
                Button("OK", role: .cancel) { model.lastForget = nil }
            }
        } message: { result in
            Text(verbatim: result.summary)
        }
    }

    /// The way from memory to the wearer's goals — a link, because goals are not memory facts.
    private var goalsLink: some View {
        NavigationLink {
            GoalsView()
        } label: {
            Label("Goals", systemImage: "target")
        }
    }

    @ViewBuilder
    private func rows(_ facts: [MemoryFact]) -> some View {
        ForEach(facts) { fact in
            NavigationLink {
                MemoryFactDetailView(model: model, factID: fact.id)
            } label: {
                MemoryFactRow(fact: fact)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if fact.capabilities.contains(.forget) {
                    Button {
                        model.requestForget(fact)
                    } label: {
                        Label("Forget", systemImage: "trash")
                    }
                    .tint(.red)
                }
            }
        }
    }
}

private struct ForgetSheetItem: Identifiable {
    let plan: MemoryForgetPlan
    var id: MemoryFactID { plan.fact.id }
}

/// One fact: its text, then where it came from and when. The "inferred" badge marks what the
/// assistant decided on its own.
struct MemoryFactRow: View {
    let fact: MemoryFact

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: fact.text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                if fact.origin.isInferred {
                    OGBadge(text: "Inferred")
                }
                OGChip(text: MemoryScreenModel.storeLabel(fact.id.store))
                if fact.createdAt > .distantPast {
                    Text(fact.createdAt, format: .dateTime.day().month(.abbreviated).year())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MemoryScreenModel.accessibilityLabel(for: fact))
    }
}

/// A fact in full: where it came from, when, and the actions its store supports.
struct MemoryFactDetailView: View {
    @ObservedObject var model: MemoryScreenModel
    @State private var factID: MemoryFactID
    @State private var draft = ""
    @Environment(\.dismiss) private var dismiss

    init(model: MemoryScreenModel, factID: MemoryFactID) {
        self.model = model
        _factID = State(initialValue: factID)
    }

    var body: some View {
        Form {
            if let fact = model.fact(factID) {
                Section {
                    Text(verbatim: fact.text)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    LabeledContent("Came from") {
                        Text(verbatim: MemoryScreenModel.originLabel(fact.origin))
                    }
                    LabeledContent("Kind") {
                        Text(verbatim: MemoryScreenModel.storeLabel(fact.id.store))
                    }
                    if fact.createdAt > .distantPast {
                        LabeledContent("Saved") {
                            Text(fact.createdAt, format: .dateTime.day().month().year())
                        }
                    }
                    if let persona = fact.persona {
                        LabeledContent("Persona") { Text(verbatim: persona) }
                    }
                    // Plan LQ §7: one tap back to the conversation, opened to read. Reading it
                    // does not make it the conversation the next voice turn joins.
                    if fact.id.store != .conversationDigest,
                       let origin = model.originatingConversation(for: fact) {
                        NavigationLink {
                            ChatThreadView(threadId: origin.threadID, activation: .onSend)
                        } label: {
                            LabeledContent("From this conversation") {
                                Text(verbatim: "\u{201C}\(origin.title)\u{201D}, "
                                     + origin.date.formatted(.dateTime.day().month(.abbreviated)))
                            }
                        }
                    }
                } header: {
                    Text("Where it came from")
                }

                if fact.id.store == .conversationDigest {
                    if !fact.details.isEmpty {
                        Section {
                            // Keyed by position: the AI writes these points and may repeat one.
                            ForEach(Array(fact.details.enumerated()), id: \.offset) { _, point in
                                Text(verbatim: point)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } header: {
                            Text("What was said")
                        } footer: {
                            Text("Written by the AI after the conversation ended. It can be wrong: open the conversation to check.")
                        }
                        .uniqueRowsCheck(fact.details)
                    }
                    if let thread = fact.conversationThreadID {
                        Section {
                            NavigationLink {
                                ChatThreadView(threadId: thread, activation: .onSend)
                            } label: {
                                Label("Open the conversation", systemImage: "bubble.left.and.bubble.right")
                            }
                        }
                    }
                }

                if fact.capabilities.contains(.correct) {
                    Section {
                        TextField("Correct value", text: $draft, axis: .vertical)
                            .onAppear { if draft.isEmpty { draft = fact.correctableValue } }
                        Button("Save correction") {
                            let result = model.correct(fact, to: draft)
                            if let newID = result.newID { factID = newID }
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || draft == fact.correctableValue)
                        if model.lastCorrectionFailed {
                            Text("That couldn't be saved. Nothing was changed.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Correct")
                    } footer: {
                        Text("The old value is replaced, not kept as history.")
                    }
                }

                if fact.capabilities.contains(.forget) {
                    Section {
                        Button("Forget this", role: .destructive) {
                            model.requestForget(fact)
                        }
                    }
                }
            } else {
                ContentUnavailableView("Forgotten", systemImage: "checkmark.circle",
                                       description: Text("This is no longer in memory."))
            }
        }
        .navigationTitle("Memory")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
    }
}

/// Shown before a forget runs: the fact, the lines of the assistant's notes that mention it, and
/// where a copy may remain.
struct MemoryForgetSheet: View {
    let plan: MemoryForgetPlan
    @Binding var removeNoteLines: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: plan.fact.text)
                } header: {
                    Text("Forget")
                }
                if !plan.noteLines.isEmpty {
                    Section {
                        ForEach(Array(plan.noteLines.enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line).font(.callout)
                        }
                        Toggle("Also remove these lines", isOn: $removeNoteLines)
                    } header: {
                        Text("The assistant's notes mention it")
                    } footer: {
                        Text("These lines were found by matching words, so check them first.")
                    }
                    .uniqueRowsCheck(plan.noteLines)
                }
                if !plan.digestPoints.isEmpty {
                    Section {
                        // Keyed by position: one note can repeat a point, and lines can match twice.
                        ForEach(Array(plan.digestPoints.enumerated()), id: \.offset) { _, point in
                            Text(verbatim: point.text).font(.callout)
                        }
                        Toggle("Also remove these", isOn: $removeNoteLines)
                    } header: {
                        Text("Notes of conversations mention it")
                    } footer: {
                        Text("These were found by matching words, so check them first.")
                    }
                    .uniqueRowsCheck(plan.digestPoints.map(\.text))
                }
                if plan.gatewayCopyPossible {
                    Section {
                        Text("A copy may have been sent to a connected gateway. Avenkin will ask it to delete that copy, but can't confirm it's gone.")
                            .font(.footnote)
                    }
                }
                if plan.conversationThreadID != nil {
                    Section {
                        if plan.fact.id.store == .conversationDigest {
                            Text("The note won't be written again. You'll be offered the chance to delete the conversation itself afterwards.")
                                .font(.footnote)
                        } else {
                            Text("It's also in the conversation where you said it. You'll be offered the chance to delete that conversation afterwards.")
                                .font(.footnote)
                        }
                    }
                }
            }
            .diagnosticScreen()
            .navigationTitle("Forget this?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Forget", role: .destructive, action: onConfirm)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
