import SwiftUI

/// Adding a trip to a tour that is already here (Plan NZ P6): what goes in, and, when the tour has
/// stops and the new plan has days, the wearer's pick of which stops the tour keeps. Opened from
/// the tour-or-project review (`TourDraftReviewView`), for the suggested tour or one chosen from
/// `TourJoinPickerView`. Nothing is written until the button; then `TourDraftFlow.join` saves the
/// documents and the tour, and the review shows what was added.
struct TourJoinView: View {
    /// The draft as the wearer reviewed it, and its conversations.
    let reviewed: TourDraft
    let conversations: [ExportConversation]
    var isTrip = true
    var tripTo: String?
    var destinationKey: String?
    let choice: TourJoin.Choice
    let session: AssistantImportSession
    let maker: AssistantImportProjectMaker
    let onJoined: (TourDraftFlow.Joined) -> Void

    @State private var join: (draft: TourDraft, conversations: [ExportConversation])?
    @State private var prepared = false
    @State private var stopChoice: TourJoin.StopChoice = .keep
    @State private var availability: AssistantImportAvailability = .available
    @State private var working = false
    @State private var gone = false

    var body: some View {
        Form {
            if let refusal = availability.refusal {
                Section {
                    OGNotice(text: refusal.sentence, systemImage: "hand.raised")
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        .accessibilityIdentifier("tourJoin.refusal")
                }
            } else if let join {
                Section {
                    Text(verbatim: TourJoinWording.adds(conversations: join.conversations.count, to: choice.name))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tourJoin.adds")
                }
                if TourJoin.asksForChoice(tour: choice.plan, newDays: join.draft.stops.count) {
                    stopsSection(join.draft)
                }
                Section {
                    Button {
                        add(join)
                    } label: {
                        Text(verbatim: TourJoinWording.addTo(choice.name))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ogProminent)
                    .disabled(working || !join.draft.canMake)
                    .accessibilityIdentifier("tourJoin.add")
                    if gone {
                        Text(verbatim: TourJoinWording.tourGone)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("tourJoin.gone")
                    }
                } footer: {
                    Text(verbatim: TourJoinWording.joinFooter)
                }
            } else if prepared {
                Section {
                    Text(verbatim: TourJoinWording.allIn(choice.name))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tourJoin.allIn")
                }
            }
        }
        // Short, so the inline title is drawn whole at the largest text size.
        .navigationTitle(Text(verbatim: TourJoinWording.addToATour))
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear {
            availability = session.availability()
            guard !prepared else { return }
            join = TourDraftFlow.joinDraft(reviewed, conversations: conversations, joining: choice.plan,
                                           isTrip: isTrip, tripTo: tripTo)
            prepared = true
        }
    }

    private func stopsSection(_ draft: TourDraft) -> some View {
        Section {
            Text(verbatim: TourJoinWording.tourStops(choice.plan.stops.count,
                                                     dates: TourJoin.dates(of: choice.plan, calendar: .current)))
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: TourJoinWording.planDays(draft.stops.count, source: draft.source, writtenOn: draft.plannedOn))
                .fixedSize(horizontal: false, vertical: true)
            Picker(selection: $stopChoice) {
                ForEach(TourJoin.StopChoice.allCases) { option in
                    Text(verbatim: TourJoinWording.choice(option))
                        .fixedSize(horizontal: false, vertical: true)
                        .tag(option)
                }
            } label: {
                Text("Stops")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("tourJoin.stopChoice")
        } header: {
            Text("Stops")
        } footer: {
            Text(verbatim: TourJoinWording.choiceFooter(stopChoice))
        }
    }

    private func add(_ join: (draft: TourDraft, conversations: [ExportConversation])) {
        availability = session.availability()
        guard availability == .available, !working else { return }
        working = true
        gone = false
        Task {
            let joined = await TourDraftFlow.join(join.draft, conversations: join.conversations, into: choice.personaId,
                                                  choice: stopChoice, destinationKey: destinationKey, maker: maker)
            working = false
            if let joined { onJoined(joined) } else { gone = true }
        }
    }
}

/// Every tour a trip may be added to, the likeliest first (`TourJoin.choices`), each opening the
/// join for that tour.
struct TourJoinPickerView<Destination: View>: View {
    let choices: [TourJoin.Choice]
    @ViewBuilder let destination: (TourJoin.Choice) -> Destination

    var body: some View {
        Form {
            Section {
                ForEach(choices) { choice in
                    NavigationLink {
                        destination(choice)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: choice.name)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: TourJoinWording.stops(choice.plan.stops.count))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            if let match = TourJoinWording.match(choice.match) {
                                Text(verbatim: match)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .accessibilityIdentifier("tourJoin.tour")
                }
            } header: {
                Text("Your tours")
            } footer: {
                Text("A trip can be one leg of a longer tour, so every tour you made or imported is here, the likeliest first. Tours somebody sent you aren't.")
            }
        }
        .navigationTitle(Text(verbatim: TourJoinWording.addToATour))
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
    }
}

/// What each import added to a tour, newest first, each with a button that removes it as a group
/// (Plan NZ P6). On a tour's screen, and on the summary the UI test opens in its place.
struct TourJoinGroupsSection: View {
    let plan: TourPlan
    let onRemove: (String) -> Void

    var body: some View {
        if let joins = plan.assistantImport?.joins, !joins.isEmpty {
            Section {
                ForEach(joins.reversed()) { join in
                    TourJoinGroupRow(join: join) { onRemove(join.id) }
                }
            } header: {
                Text(verbatim: TourJoinWording.groupsHeader)
            }
        }
    }
}

private struct TourJoinGroupRow: View {
    let join: TourImportRecord.Join
    let onRemove: () -> Void
    @State private var confirming = false

    var body: some View {
        Text(verbatim: TourJoinWording.group(join))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("tourJoin.group")
        Button(role: .destructive) {
            confirming = true
        } label: {
            Text(verbatim: TourJoinWording.removeGroup)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("tourJoin.removeGroup")
        .confirmationDialog(Text(verbatim: TourJoinWording.removeQuestion), isPresented: $confirming,
                            titleVisibility: .visible) {
            Button(role: .destructive) {
                onRemove()
            } label: {
                Text(verbatim: TourJoinWording.removeGroup)
            }
        } message: {
            Text(verbatim: TourJoinWording.removeMessage)
        }
    }
}

/// A tour already holding a trip, as the survey opens it when the app's own tour screen can't be
/// shown (the UI test, which has no app state): its name, stops and what imports added.
struct ImportedTourSummaryView: View {
    let personaId: String
    let store: TourJoinStore
    @State private var refresh = 0

    var body: some View {
        let persona = { _ = refresh; return store.personas().first { $0.id == personaId } }()
        Form {
            if let persona, let plan = persona.tour {
                Section {
                    ForEach(plan.stops) { stop in
                        Text(verbatim: stop.title)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("tourSummary.stop")
                    }
                } header: {
                    Text(verbatim: TourJoinWording.stops(plan.stops.count))
                }
                TourJoinGroupsSection(plan: plan) { joinId in
                    TourDraftFlow.removeJoin(joinId, from: personaId, store: store)
                    refresh += 1
                }
            }
        }
        .navigationTitle(Text(verbatim: persona?.displayName ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
    }
}
