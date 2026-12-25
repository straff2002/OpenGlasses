import Foundation

/// One web search, as results that can be read one at a time (Plan IZ P0). Pure.
///
/// `web_search` flattens every service's reply into a paragraph for the model. A price needs the
/// page it came from, so the same replies are read here into one shape, whichever service
/// answered. The service's own written answer is kept apart from the results: it names no page,
/// so no price is ever taken from it.
struct SearchResultSet: Equatable, Sendable {

    struct Result: Equatable, Sendable {
        var title: String
        var url: String
        var snippet: String
        /// The site's own name, when the service gives one (Brave's `profile.name`,
        /// DuckDuckGo's `AbstractSource`).
        var siteName: String?

        init(title: String = "", url: String, snippet: String = "", siteName: String? = nil) {
            self.title = title
            self.url = url
            self.snippet = snippet
            self.siteName = siteName
        }
    }

    var backend: WebSearchBackend
    /// The service's written answer, when it gives one. Never a source of prices.
    var answer: String?
    var results: [Result]

    var isEmpty: Bool { answer == nil && results.isEmpty }

    // MARK: - One parser per service

    /// Perplexity: the answer in `choices[0].message.content`; pages in `search_results` (title,
    /// address and sometimes a snippet), or failing that the bare addresses in `citations`.
    static func perplexity(_ json: [String: Any]) -> SearchResultSet {
        let choices = json["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        var results = (json["search_results"] as? [[String: Any]] ?? []).compactMap { item -> Result? in
            guard let url = text(item["url"]) else { return nil }
            return Result(title: text(item["title"]) ?? "", url: url, snippet: text(item["snippet"]) ?? "")
        }
        if results.isEmpty {
            results = (json["citations"] as? [String] ?? []).compactMap { text($0).map { Result(url: $0) } }
        }
        return SearchResultSet(backend: .perplexity, answer: text(message?["content"]), results: results)
    }

    /// Tavily: `answer`, and `results` with `title`, `url` and `content`.
    static func tavily(_ json: [String: Any]) -> SearchResultSet {
        let results = (json["results"] as? [[String: Any]] ?? []).compactMap { item -> Result? in
            guard let url = text(item["url"]) else { return nil }
            return Result(title: text(item["title"]) ?? "", url: url, snippet: text(item["content"]) ?? "")
        }
        return SearchResultSet(backend: .tavily, answer: text(json["answer"]), results: results)
    }

    /// Brave: `web.results` with `title`, `url`, `description` and the site's name in
    /// `profile.name`. Its highlight tags are stripped. It writes no answer.
    static func brave(_ json: [String: Any]) -> SearchResultSet {
        let web = json["web"] as? [String: Any]
        let results = (web?["results"] as? [[String: Any]] ?? []).compactMap { item -> Result? in
            guard let url = text(item["url"]) else { return nil }
            let profile = item["profile"] as? [String: Any]
            return Result(title: plain(item["title"]) ?? "", url: url,
                          snippet: plain(item["description"]) ?? "", siteName: text(profile?["name"]))
        }
        return SearchResultSet(backend: .brave, answer: nil, results: results)
    }

    /// SearXNG: `results` with `title`, `url` and `content`, sometimes carrying markup.
    static func searxng(_ json: [String: Any]) -> SearchResultSet {
        let results = (json["results"] as? [[String: Any]] ?? []).compactMap { item -> Result? in
            guard let url = text(item["url"]) else { return nil }
            return Result(title: plain(item["title"]) ?? "", url: url, snippet: plain(item["content"]) ?? "")
        }
        return SearchResultSet(backend: .searxng, answer: nil, results: results)
    }

    /// DuckDuckGo's instant answer: `Answer` or `AbstractText` as the answer, the abstract's own
    /// page, and the related topics that carry an address. It is an encyclopedia box, not a
    /// search, so it rarely names a shop.
    static func duckDuckGo(_ json: [String: Any]) -> SearchResultSet {
        var results: [Result] = []
        let abstract = text(json["AbstractText"])
        if let abstract, let url = text(json["AbstractURL"]) {
            results.append(Result(title: text(json["Heading"]) ?? "", url: url, snippet: abstract,
                                  siteName: text(json["AbstractSource"])))
        }
        for topic in json["RelatedTopics"] as? [[String: Any]] ?? [] {
            guard let url = text(topic["FirstURL"]), let line = plain(topic["Text"]) else { continue }
            results.append(Result(url: url, snippet: line))
        }
        return SearchResultSet(backend: .duckDuckGo, answer: text(json["Answer"]) ?? abstract, results: results)
    }

    // MARK: - Text

    /// A non-empty string, trimmed; nil for anything else a service might send in its place.
    private static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// `text`, without markup and with the few entities search snippets carry decoded.
    private static func plain(_ value: Any?) -> String? {
        guard let raw = text(value) else { return nil }
        var stripped = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in entities {
            stripped = stripped.replacingOccurrences(of: entity, with: character)
        }
        return text(stripped)
    }

    /// `&amp;` last, so "&amp;lt;" stays the text "&lt;" instead of becoming a bracket.
    private static let entities: [(String, String)] = [
        ("&quot;", "\""), ("&#x27;", "'"), ("&#39;", "'"), ("&apos;", "'"),
        ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&"),
    ]
}
