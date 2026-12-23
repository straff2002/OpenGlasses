import SwiftUI

// Dating a whole trip at once (Plan OK P1): "Trip starts on" dates every stop from one day, and
// "Move the trip" moves every dated stop together. Both show the dates before anything changes,
// and both are the pure edits on `TourPlan` (`dated(startingOn:)`, `shifted(byDays:)`), which write
// through `setDate` only.

private func dayText(_ date: Date) -> String {
    date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
}

struct TripStartSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var tour: TourPlan
    @State private var start: Date
    @State private var replacing: Set<String> = []

    init(tour: Binding<TourPlan>) {
        _tour = tour
        let plan = tour.wrappedValue
        let suggested = BookingPlacement.suggestedStart(for: plan).flatMap { TourDay.date(from: $0.dayString) }
        let first = plan.stops.compactMap(\.date).min()
        _start = State(initialValue: suggested ?? first ?? Calendar.current.startOfDay(for: Date()))
    }

    private var dating: TourPlan.TripDating { tour.dated(startingOn: start, replacing: replacing) }

    var body: some View {
        let dating = self.dating
        let handDated = Set(dating.handDated.map(\.stopId))
        NavigationStack {
            Form {
                Section {
                    DatePicker("Trip starts on", selection: $start, displayedComponents: .date)
                        .accessibilityIdentifier("tripStart.date")
                } footer: {
                    Text("Stops named for a day, like \u{201C}Day 0\u{201D} or \u{201C}Day 3\u{201D}, are dated by their number, the lowest on this day. The others follow in order, a day after the stop before.")
                }

                Section("Dates") {
                    // By position: a project file from elsewhere can repeat a stop's id.
                    ForEach(Array(dating.proposed.enumerated()), id: \.offset) { _, proposal in
                        let title = tour.stops.first { $0.id == proposal.stopId }?.title ?? ""
                        if handDated.contains(proposal.stopId), let current = proposal.current {
                            Toggle(isOn: Binding(get: { replacing.contains(proposal.stopId) },
                                                 set: { if $0 { replacing.insert(proposal.stopId) } else { replacing.remove(proposal.stopId) } })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: title)
                                    Text("Dated by hand for \(dayText(current)). Switch on to use \(dayText(proposal.proposed)).")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityIdentifier("tripStart.handDated")
                        } else {
                            LabeledContent {
                                Text(verbatim: dayText(proposal.proposed))
                            } label: {
                                Text(verbatim: title)
                            }
                            .accessibilityIdentifier("tripStart.stop")
                        }
                    }
                }

                let unplaced = BookingPlacement.unplaced(dating.plan)
                if !tour.bookings.isEmpty {
                    Section {
                        Text(unplaced.isEmpty
                             ? "Every booking falls on a stop's day."
                             : "\(unplaced.count) of the bookings fall on no stop's day. Their dates are the booking's, and don't move.")
                            .font(.footnote)
                    }
                }
            }
            .ogFormStyle()
            .navigationTitle("Trip starts on")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Date the stops") {
                        tour = dating.plan
                        dismiss()
                    }
                    .disabled(tour.stops.isEmpty)
                    .accessibilityIdentifier("tripStart.apply")
                }
            }
        }
    }
}

struct TripMoveSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var tour: TourPlan
    @State private var days = 1

    private var moved: TourPlan { tour.shifted(byDays: days) }

    var body: some View {
        let moved = self.moved
        let wasPlaced = Set(BookingPlacement.placed(tour).filter { $0.stopId != nil }.map { $0.booking.id })
        let leftBehind = BookingPlacement.unplaced(moved).filter { wasPlaced.contains($0.id) }
        NavigationStack {
            Form {
                Section {
                    Stepper(value: Binding(get: { days }, set: { days = $0 == 0 ? (days > 0 ? -1 : 1) : $0 }), in: -90...90) {
                        Text(days > 0
                             ? (days == 1 ? "1 day later" : "\(days) days later")
                             : (days == -1 ? "1 day earlier" : "\(-days) days earlier"))
                    }
                    .accessibilityIdentifier("tripMove.days")
                } footer: {
                    Text("Every dated stop moves by the same number of days. Bookings stay on the dates the airline or the hotel gave them.")
                }

                Section("Dates") {
                    ForEach(Array(moved.stops.filter { $0.date != nil }.enumerated()), id: \.offset) { _, stop in
                        LabeledContent {
                            Text(verbatim: stop.date.map(dayText) ?? "")
                        } label: {
                            Text(verbatim: stop.title)
                        }
                    }
                }

                if !leftBehind.isEmpty {
                    Section {
                        ForEach(leftBehind) { booking in
                            BookingRow(booking: booking, stopTitle: nil)
                        }
                    } header: {
                        Text("No longer on a stop's day")
                    } footer: {
                        Text("Change the booking with the airline or the hotel, or move a stop to its day.")
                    }
                    .accessibilityIdentifier("tripMove.leftBehind")
                }
            }
            .ogFormStyle()
            .navigationTitle("Move the trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move Dates") {
                        tour = moved
                        dismiss()
                    }
                    .accessibilityIdentifier("tripMove.apply")
                }
            }
        }
    }
}
