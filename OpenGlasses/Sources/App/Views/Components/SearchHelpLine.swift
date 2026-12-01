import SwiftUI

/// What a search box looks through ("Search by job number, customer or machine"), as text that
/// wraps. It shows from when the box is tapped until something is typed, like a prompt does.
///
/// iOS keeps a prompt on one line and shrinks one that doesn't fit, so at a large text size a long
/// prompt is drawn smaller than the size the person chose. So no search box in the app sets a
/// prompt: iOS's own translated "Search" fits at every size, and a screen that needs to say more
/// puts this line first in its list (`SearchPromptGuardTests`).
///
/// It has to be inside the searchable content: that is where iOS says a search is under way.
struct SearchHelpLine: View {
    let text: LocalizedStringKey
    let query: String

    @Environment(\.isSearching) private var isSearching

    init(_ text: LocalizedStringKey, query: String) {
        self.text = text
        self.query = query
    }

    var body: some View {
        if isSearching, query.isEmpty {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(OGTheme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
    }
}
