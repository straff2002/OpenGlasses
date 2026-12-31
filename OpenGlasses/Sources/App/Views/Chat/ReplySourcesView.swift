import SwiftUI
import WebKit

/// What a reply carries under it in the thread (Plan KZ §6): **Sources (n)**, and for a grounded
/// Gemini reply Google's Search Suggestions, rendered from Google's own snippet.
struct ReplyAttachmentsView: View {
    let attachments: ReplyAttachments

    var body: some View {
        if !attachments.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                // First: Google asks for its sources directly after the answer.
                if let use = attachments.googleMaps {
                    GoogleMapsSourcesView(use: use)
                }
                if !attachments.sources.isEmpty {
                    WebSourcesButton(sources: attachments.sources)
                }
                RecordingCitationsView(citations: attachments.recordings)
                if let suggestions = attachments.suggestions {
                    SearchSuggestionsView(suggestions: suggestions)
                }
            }
        }
    }
}

/// Google Maps, named the way Google asks: its own words, regular weight, on one line.
struct GoogleMapsCredit: View {
    var name = GoogleMapsAnswer.name

    var body: some View {
        Text(verbatim: name)
            .font(.footnote.weight(.regular))
            .foregroundStyle(Color(.label))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// Under a reply that used Google Maps: who it came from, the sources one tap away, and the notice.
struct GoogleMapsSourcesView: View {
    let use: GoogleMapsUse
    @State private var showing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GoogleMapsCredit()
            if !use.sources.isEmpty {
                Button {
                    showing = true
                } label: {
                    Label("Sources (\(use.sources.count))", systemImage: "mappin.and.ellipse")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint(Text("Lists the Google Maps sources of this answer"))
            }
            Text(GoogleMapsNotice.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $showing) {
            NavigationStack {
                List(use.sources, id: \.self) { source in
                    if let url = source.url.flatMap(URL.init(string:)) {
                        Link(destination: url) { row(source) }
                    } else {
                        row(source)
                    }
                }
                .ogFormStyle()
                .navigationTitle("Sources")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showing = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func row(_ source: GoogleMapsSource) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: source.title)
                .font(.body)
                .foregroundStyle(Color(.label))
            GoogleMapsCredit(name: source.credit)
        }
    }
}

/// The recordings an answer came from, each opened at the time it came from (Plan PH P2).
struct RecordingCitationsView: View {
    let citations: [RecordingCitation]
    @Environment(\.citationOpener) private var opener

    var body: some View {
        ForEach(citations) { citation in
            if let title = opener.recordingTitle(citation.recording) {
                Button {
                    opener.openRecording(citation)
                } label: {
                    Label {
                        Text(verbatim: Self.label(title: title, time: citation.time))
                            .multilineTextAlignment(.leading)
                    } icon: {
                        Image(systemName: "waveform")
                    }
                    .font(.caption)
                    .frame(minHeight: OGMetrics.minTouchTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(verbatim: Self.spokenLabel(title: title, time: citation.time)))
                .accessibilityHint("Opens the recording this answer came from")
            }
        }
    }

    static func label(title: String, time: TimeInterval?) -> String {
        guard let time else { return title }
        return "\(title), \(RecordingTimeFormatter.string(from: time))"
    }

    static func spokenLabel(title: String, time: TimeInterval?) -> String {
        guard let time else { return String(localized: "Open \(title)") }
        return String(localized: "Open \(title) at \(RecordingTimeFormatter.spoken(from: time))",
                      comment: "Opens a recording at a time in it: the recording's title, then the time in words.")
    }
}

/// **Sources (n)**: tapping lists the pages by title and site; each opens in Safari.
struct WebSourcesButton: View {
    let sources: [WebSource]
    @State private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            Label("Sources (\(sources.count))", systemImage: "link")
                .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityHint(Text("Lists the web pages this answer used"))
        .sheet(isPresented: $showing) {
            NavigationStack {
                List(sources, id: \.url) { source in
                    if let url = URL(string: source.url) {
                        Link(destination: url) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Text(source.site)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .ogFormStyle()
                .navigationTitle("Sources")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showing = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

/// Google's Search Suggestions under a grounded Gemini reply, as Google returns them: the
/// snippet is loaded unaltered into a small web view that does not scroll and is as tall as its
/// content. A tapped suggestion opens in Safari directly (`SearchSuggestionsLinkPolicy`): no
/// in-app browser, no interstitial, no tracking, and nothing is logged.
struct SearchSuggestionsView: View {
    let suggestions: SearchSuggestions
    @State private var height: CGFloat = 44

    var body: some View {
        SearchSuggestionsWebView(html: suggestions.renderedContent, height: $height)
            .frame(height: height)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(Text("Google search suggestions"))
    }
}

private struct SearchSuggestionsWebView: UIViewRepresentable {
    let html: String
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Nothing kept between snippets: no cookies, no cache, no site data.
        configuration.websiteDataStore = .nonPersistent()
        // The snippet is markup and style; nothing in it needs to run.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        context.coordinator.loaded = html
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        context.coordinator.initialLoadDone = false
        view.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var height: Binding<CGFloat>
        var loaded: String?
        var initialLoadDone = false

        init(height: Binding<CGFloat>) { self.height = height }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            let navigation: SearchSuggestionsLinkPolicy.Navigation
            if navigationAction.navigationType == .linkActivated {
                navigation = .linkTapped
            } else if !initialLoadDone, navigationAction.navigationType == .other,
                      navigationAction.request.url?.absoluteString == "about:blank" {
                navigation = .initialLoad
            } else {
                navigation = .other
            }
            switch SearchSuggestionsLinkPolicy.action(for: navigation, url: navigationAction.request.url) {
            case .allow:
                decisionHandler(.allow)
            case .openInSafari(let url):
                decisionHandler(.cancel)
                UIApplication.shared.open(url)
            case .cancel:
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            initialLoadDone = true
            webView.evaluateJavaScript("document.body.scrollHeight") { [weak self] value, _ in
                guard let self, let measured = value as? CGFloat ?? (value as? Double).map({ CGFloat($0) }),
                      measured > 0 else { return }
                self.height.wrappedValue = min(max(measured, 32), 240)
            }
        }
    }
}
