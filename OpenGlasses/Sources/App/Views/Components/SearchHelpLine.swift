import SwiftUI

/// What a search box looks through ("Search by job number, customer or machine"), as text that
/// wraps. It shows from when the box is tapped until something is typed, like a prompt does.
///
/// iOS keeps a prompt on one line. In a navigation bar it shrinks one that doesn't fit, and in a
/// sheet it cuts it off, sooner once the box is tapped and the close button takes its share. So no
/// search box in the app sets a prompt (`SearchPromptGuardTests`): iOS's own translated "Search" is
/// the shortest there is. A screen that needs to say more puts this line first in its list.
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
            // A section of its own, so the card below keeps its rounded corners.
            Section {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(OGTheme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(EdgeInsets(top: 4, leading: OGMetrics.rowHorizontalPadding,
                                              bottom: 4, trailing: OGMetrics.rowHorizontalPadding))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            .listSectionSpacing(.compact)
        }
    }
}
