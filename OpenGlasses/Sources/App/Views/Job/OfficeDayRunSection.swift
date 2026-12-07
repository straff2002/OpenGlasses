import SwiftUI

/// Today's run, at the top of the Jobs list (Contracts/day-runs.md): the stops the office planned
/// for this technician's day, in its order, with the office's times and Directions.
///
/// It is the office's plan, shown as such. A stop whose job is on this phone opens it; a crew
/// stop — a job whose file went to the lead's phone — shows its title and address and opens
/// nothing. Nothing here starts, reorders or edits a job.
struct OfficeDayRunSection: View {
    @ObservedObject var service: OfficeDayRunService
    /// Where a stop's job is on this phone, if it is.
    let route: (OfficeDayRun.Stop) -> JobRoute?
    let onOpen: (JobRoute) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        ForEach(service.runsFromToday(), id: \.day) { run in
            Section {
                if run.stops.isEmpty {
                    Text("Nothing booked.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(run.stops.enumerated()), id: \.element.jobID) { index, stop in
                        stopRow(stop, number: index + 1, offset: run.utcOffsetMinutes)
                    }
                    if let url = OfficeDayRunService.route(run) {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Directions for the whole run", systemImage: "map")
                        }
                    }
                }
            } header: {
                Text(title(run))
            } footer: {
                Text("Times are the office's. The office can change this run; the latest one it sends is shown.")
            }
        }
    }

    private func title(_ run: OfficeDayRun.Run) -> String {
        let today = OfficeDayRunService.businessDay(Int64(Date().timeIntervalSince1970),
                                                    offsetMinutes: run.utcOffsetMinutes)
        return run.day == today ? String(localized: "Today's run") : String(localized: "Run for \(run.day)")
    }

    @ViewBuilder
    private func stopRow(_ stop: OfficeDayRun.Stop, number: Int, offset: Int64) -> some View {
        let destination = stop.isCrew ? nil : route(stop)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(stop.title)
                    .font(.body)
                Text(OfficeDayRunService.time(stop, offsetMinutes: offset))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !stop.address.isEmpty {
                    Text(stop.address)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if stop.isCrew {
                    Text("Crew: the job is on the lead's phone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { if let destination { onOpen(destination) } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(destination == nil ? [] : .isButton)
            .accessibilityAction { if let destination { onOpen(destination) } }
            if let url = OfficeDayRunService.directions(to: stop) {
                Button {
                    openURL(url)
                } label: {
                    Image(systemName: "arrow.triangle.turn.up.right.diamond")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Directions to \(stop.title)"))
            }
        }
    }
}
