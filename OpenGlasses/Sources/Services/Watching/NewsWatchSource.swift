import Foundation

/// The news search behind a watched topic (Plan JO): the feed `get_news` reads, asked for the last
/// week in the phone's own language and country. The topic is all that is sent.
struct NewsWatchSource {
    enum Failure: Error { case badAddress, badResponse }

    var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    func headlines(on topic: String, locale: Locale = .current) async throws -> [WatchHeadline] {
        try MedicalEgressGuard.check(.newsHeadlines)
        guard let url = Self.address(topic: topic, locale: locale) else { throw Failure.badAddress }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.badResponse }
        return NewsFeedParser.headlines(in: data)
    }

    /// The search orders by relevance and holds a hundred, so without the week a busy topic's new
    /// headlines could be left out for old ones.
    static func address(topic: String, locale: Locale) -> URL? {
        let region = locale.region?.identifier ?? "US"
        let language = locale.language.languageCode?.identifier ?? "en"
        // The feed tells Chinese apart by script. Any other it finds the nearest edition for.
        let edition = language == "zh" ? "zh-\(locale.language.script?.identifier ?? "Hans")" : language
        var parts = URLComponents(string: "https://news.google.com/rss/search")
        parts?.queryItems = [
            URLQueryItem(name: "q", value: "\(topic) when:7d"),
            URLQueryItem(name: "hl", value: "\(edition)-\(region)"),
            URLQueryItem(name: "gl", value: region),
            URLQueryItem(name: "ceid", value: "\(region):\(edition)"),
        ]
        // Left alone by `URLComponents`, and a space to the server.
        let query = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = query
        return parts?.url
    }
}
