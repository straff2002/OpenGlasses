import SwiftUI

/// Where one document of a tour belongs: to the whole trip, or to one or more of its stops. Shown
/// after a document is added from the tour's own screen, and from the document itself afterwards.
/// A document in no stop is the whole trip's, so there is always exactly one answer.
struct TourDocumentPlacementSheet: View {
    @Environment(\.dismiss) private var dismiss
    let documentId: String
    let name: String
    @Binding var tour: TourPlan

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    choice(String(localized: "The whole trip"), isOn: tour.isForWholeTrip(documentId: documentId)) {
                        tour.detachEverywhere(documentId: documentId)
                    }
                    .accessibilityIdentifier("tourPlacement.wholeTrip")
                } header: {
                    Text(name)
                }
                Section {
                    ForEach(tour.stops) { stop in
                        let isOn = stop.documentIds.contains(documentId)
                        choice(stop.title, isOn: isOn) {
                            if isOn { tour.detach(documentId: documentId, fromStop: stop.id) }
                            else { tour.attach(documentId: documentId, toStop: stop.id) }
                        }
                        .accessibilityIdentifier("tourPlacement.stop")
                    }
                } header: {
                    Text("Stops (\(tour.stops.count))")
                } footer: {
                    Text("Choose as many stops as you like. With none chosen, the document is for the whole trip.")
                }
            }
            .navigationTitle("Where it belongs")
            .navigationBarTitleDisplayMode(.inline)
            .ogFormStyle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("tourPlacement.done")
                }
            }
        }
    }

    private func choice(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Color(.label))
                Spacer()
                if isOn { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
