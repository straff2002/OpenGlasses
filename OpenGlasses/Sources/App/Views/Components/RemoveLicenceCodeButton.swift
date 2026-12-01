import SwiftUI

/// A button that removes the stored licence code, after saying what that changes about this
/// phone's reports (`ReportPhone.licenceRemovalMessage`). Every button that removes one is this.
struct RemoveLicenceCodeButton<Label: View>: View {
    var role: ButtonRole?
    let remove: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var message: String?

    var body: some View {
        Button(role: role) {
            message = ReportPhone.current.licenceRemovalMessage(medicalCompliance: Config.hipaaMode)
        } label: {
            label()
        }
        .alert("Remove this licence code?", isPresented: Binding(get: { message != nil },
                                                                 set: { if !$0 { message = nil } }),
               presenting: message) { _ in
            Button("Remove Licence", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: { text in
            Text(verbatim: text)
        }
    }
}
