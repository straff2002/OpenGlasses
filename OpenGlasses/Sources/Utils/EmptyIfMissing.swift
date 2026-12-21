import Foundation

/// A list stored property that decodes as empty when its key is missing, so a type that gains one
/// keeps reading what it wrote before, with no hand-written `init(from:)` (which would have to name
/// every other property, and silently drop one added later without it).
@propertyWrapper
struct EmptyIfMissing<Element: Codable & Equatable>: Codable, Equatable {
    var wrappedValue: [Element]

    init(wrappedValue: [Element] = []) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode([Element].self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// Chosen over the generic `decode` by the synthesised `init(from:)`: a missing key, or a null,
    /// is an empty list.
    func decode<Element>(_ type: EmptyIfMissing<Element>.Type, forKey key: Key) throws -> EmptyIfMissing<Element> {
        try decodeIfPresent(type, forKey: key) ?? EmptyIfMissing()
    }
}
