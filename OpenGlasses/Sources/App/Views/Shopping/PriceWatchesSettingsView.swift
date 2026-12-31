import SwiftUI

/// Price watches (Plan IZ P2): what is being watched and what each check last saw, the switch
/// for the twice-daily check, and the ways to stop and delete. A watch is set by asking for one;
/// nothing here starts one.
struct PriceWatchesSettingsView: View {
    @ObservedObject private var store: PriceWatchStore
    @State private var checksOn = Config.priceChecksEnabled
    @State private var confirmDeleteAll = false

    init(store: PriceWatchStore? = nil) {
        _store = ObservedObject(wrappedValue: store ?? PriceWatchStore.shared)
    }

    private var homeCurrency: String { Locale.current.currency?.identifier ?? "USD" }
    private var finished: [PriceWatch] { store.watches.filter { $0.state != .watching }.reversed() }

    var body: some View {
        Form {
            checkSection
            if store.isUnreadable {
                unreadableSection
            } else {
                watchingSection
                if !finished.isEmpty { finishedSection }
            }
            if store.isUnreadable || !store.watches.isEmpty { deleteSection }
        }
        .navigationTitle("Price Watches")
        .ogFormStyle()
        .onAppear { store.reload() }
    }

    // MARK: - The check

    private var checkSection: some View {
        Section {
            Toggle("Check Prices Twice a Day", isOn: $checksOn)
                .onChange(of: checksOn) { _, value in Config.priceChecksEnabled = value }
        } footer: {
            Text("Each watch is one web search, in the morning and in the evening. If Avenkin is closed, your phone decides when, so it can be late. At most \(PriceCheckPlanner.dailyBudget) searches a day. Checks wait while the phone is offline or saving power, and never run in Medical Compliance mode.")
        }
    }

    // MARK: - Watching

    private var watchingSection: some View {
        Section {
            if store.active.isEmpty {
                ContentUnavailableView {
                    Label("No Price Watches", systemImage: "tag")
                } description: {
                    Text("Ask for one: \"tell me if this drops under six dollars.\"")
                }
            } else {
                ForEach(store.active) { watch in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(PriceWatchPhraser.name(watch)).font(.headline)
                        Text(wanted(watch))
                        Text(lastSeen(watch)).font(.footnote).foregroundStyle(.secondary)
                        Text("Ends \(watch.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Stop Watching", role: .destructive) { store.stop(watch.id) }
                    }
                }
            }
        } header: {
            Text("Watching")
        }
    }

    // MARK: - Finished

    private var finishedSection: some View {
        Section {
            ForEach(finished) { watch in
                VStack(alignment: .leading, spacing: 4) {
                    Text(PriceWatchPhraser.name(watch))
                    Text(outcome(watch)).font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Delete", role: .destructive) { store.remove(watch.id) }
                }
            }
        } header: {
            Text("Finished")
        }
    }

    // MARK: - Unreadable, and delete

    private var unreadableSection: some View {
        Section {
            Label("The price watches on this phone can't be read right now.", systemImage: "exclamationmark.triangle")
        } footer: {
            Text("They are left as they are. If this stays after unlocking the phone and reopening Avenkin, deleting them is the way to start again.")
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Delete All Price Watches", role: .destructive) { confirmDeleteAll = true }
                .confirmationDialog("Delete every price watch?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                    Button("Delete All", role: .destructive) { store.deleteAll() }
                }
        }
    }

    // MARK: - Lines

    private func wanted(_ watch: PriceWatch) -> String {
        let condition = PriceWatchPhraser.wearerCondition(watch.condition, homeCurrency: homeCurrency)
        return String(localized: "Tell me when it is \(condition)")
    }

    private func lastSeen(_ watch: PriceWatch) -> String {
        guard let best = watch.lastBest else { return String(localized: "No price found yet") }
        let amount = ProductPhraser.money(best.amount, currency: best.currency, homeCurrency: homeCurrency)
        return best.isApproximate
            ? String(localized: "Last seen: from \(amount) at \(best.store)")
            : String(localized: "Last seen: \(amount) at \(best.store)")
    }

    private func outcome(_ watch: PriceWatch) -> String {
        switch watch.state {
        case .met:
            guard let best = watch.lastBest else { return String(localized: "The price dropped") }
            let amount = ProductPhraser.money(best.amount, currency: best.currency, homeCurrency: homeCurrency)
            return String(localized: "Dropped to \(amount) at \(best.store)")
        case .expired:
            return String(localized: "Ended after 30 days")
        case .stopped, .watching:
            return String(localized: "Stopped")
        }
    }
}
