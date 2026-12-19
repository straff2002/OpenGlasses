import SwiftUI

/// Under a manual some pages of which could not be read (Plan MA P7): which pages, and a button that
/// reads them again. Drawn by Custom Vaults and My Manuals for as long as the ledger lists any.
struct UnreadPagesNotice: View {
    let title: String
    let pages: [Int]
    /// Where the row's own VoiceOver label already says the warning, it is not said twice.
    var isSpokenByRow = false
    var isBusy = false
    /// Nil where the pages can't be read again here: the warning still stands.
    var readAgain: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            OGStatusLabel(UnreadManualPages.warning(pages), kind: .warn)
                .accessibilityHidden(isSpokenByRow)
            if let readAgain {
                Button(action: readAgain) {
                    // Two literals rather than one ternary, so both stay in the string catalogue.
                    Group {
                        if pages.count == 1 { Text("Read this page again") } else { Text("Read these pages again") }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
                .buttonStyle(.borderless)
                .disabled(isBusy)
                .accessibilityHint(Text("Reads the missing pages of “\(title)” and adds them to the manual."))
            }
        }
    }
}
