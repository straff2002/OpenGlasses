import SwiftUI

/// The next two weeks of the wearer's shifts, each day there to change, and how My Day follows them
/// (Plan PS P2). The pattern itself is set by saying it.
struct ShiftsSettingsView: View {
    @StateObject private var model: ShiftsScreenModel
    @AppStorage("myDayQuietHoursEnabled") private var quietHoursOn = true
    @State private var confirmRemove = false

    init(store: ShiftStore = .shared) {
        _model = StateObject(wrappedValue: ShiftsScreenModel(store: store))
    }

    var body: some View {
        Form {
            if model.isDamaged {
                damagedSection
                removeSection
            } else if let plan = model.plan {
                daysSection
                followingSection(plan)
                removeSection
            } else {
                emptySection
            }
        }
        .ogFormStyle()
        .navigationTitle("Shifts")
        .onAppear { model.reload() }
    }

    // MARK: - The days

    private var daysSection: some View {
        Section("Next 14 Days") {
            ForEach(model.rows) { row in
                NavigationLink {
                    ShiftDayEditor(model: model, date: row.date)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text(verbatim: row.title)
                            Spacer()
                            details(row).multilineTextAlignment(.trailing)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: row.title)
                            details(row)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func details(_ row: ShiftDayRow) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(verbatim: row.detail).foregroundStyle(.secondary)
            if row.isChanged {
                Text("Changed", comment: "Shifts: under a day that differs from the pattern.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - What follows them

    private func followingSection(_ plan: ShiftPlan) -> some View {
        Section("My Day") {
            Picker("Briefing before a shift", selection: Binding(get: { plan.briefingLeadMinutes },
                                                                set: { model.setLead($0) })) {
                ForEach(ShiftsScreenModel.leads(including: plan.briefingLeadMinutes), id: \.self) { minutes in
                    Text(verbatim: ShiftsScreenModel.length(minutes)).tag(minutes)
                }
            }
            if quietHoursOn {
                Toggle("Quiet hours follow shifts", isOn: Binding(get: { plan.quietHoursFollowShifts },
                                                                  set: { model.setQuietHoursFollow($0) }))
            }
        }
    }

    // MARK: - The rest

    private var emptySection: some View {
        Section {
            ContentUnavailableView {
                Label("No Shifts Set", systemImage: "calendar.badge.clock")
            } description: {
                Text("Say how you work: \"I work four on, four off. Nights from Monday, seven to seven.\"")
            }
        }
    }

    private var damagedSection: some View {
        Section {
            Label("Your shifts can't be read.", systemImage: "exclamationmark.triangle")
        } footer: {
            Text("Remove them to set them again.")
        }
    }

    private var removeSection: some View {
        Section {
            Button("Remove Shifts", role: .destructive) { confirmRemove = true }
                .confirmationDialog("Remove your shifts? My Day goes back to its usual times.", isPresented: $confirmRemove,
                                    titleVisibility: .visible) {
                    Button("Remove Shifts", role: .destructive) { model.removeAll() }
                }
        }
    }
}

/// One day: off, one of the pattern's shifts, or other times.
struct ShiftDayEditor: View {
    @ObservedObject var model: ShiftsScreenModel
    let date: ShiftDate
    @Environment(\.dismiss) private var dismiss
    @State private var choice: ShiftDayChoice
    @State private var start: Date
    @State private var end: Date
    @State private var couldNotSave = false

    init(model: ShiftsScreenModel, date: ShiftDate) {
        self.model = model
        self.date = date
        let day = model.plan?.day(on: date) ?? .off
        _choice = State(initialValue: ShiftDayChoice(day, in: model.plan))
        _start = State(initialValue: Self.clock(day.times?.startMinute ?? 9 * 60))
        _end = State(initialValue: Self.clock(day.times?.endMinute ?? 17 * 60))
    }

    var body: some View {
        Form {
            Section {
                Picker("Shift", selection: $choice) {
                    Text("Off", comment: "Shifts: a choice for one day, no work.").tag(ShiftDayChoice.off)
                    ForEach(Array((model.plan?.pattern.shifts ?? []).enumerated()), id: \.offset) { index, times in
                        Text(verbatim: model.words.shift(times)).tag(ShiftDayChoice.pattern(index))
                    }
                    Text("Other times", comment: "Shifts: a choice for one day, a shift with its own times.").tag(ShiftDayChoice.other)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if choice == .other {
                    DatePicker("Starts", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: $end, displayedComponents: .hourAndMinute)
                }
            }
            if model.plan?.isChanged(date) == true {
                Section {
                    Button("Back to the Pattern") { finish(model.restore(date)) }
                }
            }
        }
        .ogFormStyle()
        .navigationTitle(Text(verbatim: model.words.date(date)))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { finish(model.set(date, to: chosen)) }
            }
        }
        .alert("Couldn't save that day.", isPresented: $couldNotSave) {}
    }

    private var chosen: ShiftDay {
        choice.day(in: model.plan, start: Self.minutes(start), end: Self.minutes(end))
    }

    private func finish(_ saved: Bool) {
        if saved { dismiss() } else { couldNotSave = true }
    }

    private static func clock(_ minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }

    private static func minutes(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
