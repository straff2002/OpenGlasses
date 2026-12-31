import Foundation

/// Reads the headlines of a news feed (RSS 2.0). Pure: bytes in, headlines out.
///
/// An item with no title or no readable date is left out, as a watcher can't tell whether it is new.
final class NewsFeedParser: NSObject, XMLParserDelegate {

    static func headlines(in data: Data) -> [WatchHeadline] {
        let reader = NewsFeedParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        // A feed cut off half way still gives the items before the cut.
        parser.parse()
        return reader.headlines
    }

    private var headlines: [WatchHeadline] = []
    private var item: [String: String]?
    private var field: String?

    private static let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter
    }()

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "item" { item = [:] }
        field = ["title", "pubDate", "source"].contains(name) ? name : nil
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let field, item != nil else { return }
        item?[field, default: ""] += string
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        guard let field, item != nil, let string = String(data: block, encoding: .utf8) else { return }
        item?[field, default: ""] += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        field = nil
        guard name == "item", let read = item else { return }
        item = nil
        let publisher = Self.line(read["source"])
        guard var title = Self.line(read["title"]), let published = Self.line(read["pubDate"]).flatMap(Self.dates.date(from:)) else { return }
        // "Headline - Publisher": the name is no part of the headline, so it can't match a topic.
        if let publisher, title.hasSuffix(" - \(publisher)") { title.removeLast(publisher.count + 3) }
        guard !title.isEmpty else { return }
        headlines.append(WatchHeadline(title: title, publisher: publisher, published: published))
    }

    private static func line(_ text: String?) -> String? {
        let line = (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : line
    }
}
