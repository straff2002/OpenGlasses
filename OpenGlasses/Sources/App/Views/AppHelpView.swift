import SwiftUI

/// The same answers as voice and chat, available before the assistant is configured.
struct AppHelpView: View {
    @State private var query = ""

    var body: some View {
        let topics = AppHelp.search(query)
        List {
            if topics.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ForEach(AppHelpSection.allCases, id: \.self) { section in
                    Section {
                        ForEach(topics.filter { $0.section == section }) { topic in
                            topicLink(topic)
                        }
                    } header: {
                        Text(section.title)
                    }
                }
            } else {
                ForEach(topics) { topic in
                    topicLink(topic)
                }
            }
        }
        .ogFormStyle()
        .navigationTitle("Help")
        .searchable(text: $query, prompt: "Search Help")
    }

    private func topicLink(_ topic: AppHelpTopic) -> some View {
        NavigationLink {
            AppHelpTopicView(topic: topic)
        } label: {
            Text(topic.title)
        }
    }
}

private struct AppHelpTopicView: View {
    let topic: AppHelpTopic

    var body: some View {
        let environment = AppHelpEnvironment.current()
        ScrollView {
            Text(environment.answer(.topic(topic.id)))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding()
        }
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AppHelpSheet: View {
    @Environment(\.dismiss) private var dismiss
    var startingTopic: AppHelpTopic? = nil

    var body: some View {
        NavigationStack {
            Group {
                if let startingTopic {
                    AppHelpTopicView(topic: startingTopic)
                } else {
                    AppHelpView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
