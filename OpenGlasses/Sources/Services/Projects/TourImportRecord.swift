import Foundation

/// What a tour remembers of the old conversations it was made or joined from (Plan NZ P6): the
/// places they were about and each conversation's own id, so a later import of the same trip
/// joins this tour rather than making a second one, and never adds a conversation twice. No text
/// is kept here: the conversations' text is in the tour's documents.
///
/// Kept on `TourPlan.assistantImport`. A tour from before P6, or one made by hand, has none until
/// an import joins it. Never written into a file that is sent (`TourSending` writes stops and
/// documents only).
struct TourImportRecord: Codable, Equatable {

    /// One conversation, by the assistant whose export it came from and its own id there.
    struct Conversation: Codable, Hashable {
        /// `ExportArchiveReader.Kind.rawValue`: "chatGPT" or "claude".
        var assistant: String
        /// `ExportConversation.exportId`.
        var id: String

        init(assistant: String, id: String) {
            self.assistant = assistant
            self.id = id
        }

        init?(_ conversation: ExportConversation, from source: ExportArchiveReader.Kind) {
            guard let id = conversation.exportId else { return nil }
            self.init(assistant: source.rawValue, id: id)
        }
    }

    /// What one import added to a tour that was already here, so it can be taken back whole.
    struct Join: Codable, Equatable, Identifiable {
        var id: String
        /// When the wearer added it.
        var addedOn: Date
        /// `ExportArchiveReader.Kind.rawValue` of the export it came from.
        var assistant: String
        /// The conversations it added to `conversations`.
        var conversations: [Conversation]
        /// The places it added to `destinations`.
        var destinations: [String]
        /// The documents it saved in the tour.
        var documentIds: [String]
        /// The stops it added (the new plan's days, when the wearer chose to use them).
        var stopIds: [String]
        /// The tour's stops as they were, when the wearer chose this plan's days instead. Nil when
        /// it replaced none.
        var replacedStops: [TourStop]?
    }

    /// The places the tour's trips were about, as `ExportSurvey.Destination.key` (folded).
    var destinations: [String]
    var conversations: [Conversation]
    /// Each later import that joined the tour, oldest first. The import that made it is none.
    var joins: [Join]

    init(destinations: [String] = [], conversations: [Conversation] = [], joins: [Join] = []) {
        self.destinations = destinations
        self.conversations = conversations
        self.joins = joins
    }

    func holds(_ conversation: Conversation) -> Bool { conversations.contains(conversation) }

    /// The same record with one document id swapped for another, as when a document an import added
    /// is replaced or its text edited: in what each join added, and in the stops it would bring back.
    func replacingDocument(_ old: String, with new: String) -> TourImportRecord {
        var copy = self
        copy.joins = joins.map { join in
            var swapped = join
            swapped.documentIds = join.documentIds.map { $0 == old ? new : $0 }
            swapped.replacedStops = join.replacedStops?.map { $0.replacingDocument(old, with: new) }
            return swapped
        }
        return copy
    }
}
