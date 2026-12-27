import Foundation

/// One picture the wearer sends to an agent of theirs (Plan OB, "Pictures").
struct OutgoingPicture: Equatable, Sendable {
    let id: UUID
    let jpeg: Data
    /// What the wearer said about it. May be empty.
    let note: String
    let sentAt: Date

    static let maxNoteLength = 500

    init(jpeg: Data, note: String?, sentAt: Date, id: UUID = UUID()) {
        self.id = id
        self.jpeg = jpeg
        self.note = String(AgentRelayMessage.normalised(note ?? "").prefix(Self.maxNoteLength))
        self.sentAt = sentAt
    }

    /// What goes inside the seal for the relay: `{jpeg, note, sent_at}`, the picture in standard base64.
    func sealedContents() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(["jpeg": jpeg.base64EncodedString(), "note": note, "sent_at": sentAt.formatted(.iso8601)])
    }
}
