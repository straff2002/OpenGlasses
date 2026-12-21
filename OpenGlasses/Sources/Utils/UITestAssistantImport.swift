#if DEBUG
import SwiftUI

/// Plan NZ P1 — the shipping Memory screen over stores made for the UI-test run only, with an
/// invented answer from an old assistant already in the import screen's paste box, and (P2) an
/// invented ChatGPT export that "Choose the export file or folder" reads in place of Files.
///
/// **This whole file is behind `#if DEBUG`, so a Release binary contains none of it.** The saved
/// facts and the knowledge graph live in a fresh temporary folder each launch, so the test keeps
/// and removes an import without touching the wearer's memory, `BrainStore.shared` or the app's
/// own stores. The paste is handed to the paste box as a paste puts it there, so the test does
/// not depend on the simulator's keyboard. Every name and detail in it is invented.
struct UITestAssistantImport: View {

    /// An invented answer, in the shape the request asks for, with one private detail.
    static let paste = """
    Here is everything I remember about you:

    ```text
    [2026-03-02] - Runs a two-person bike repair shop called Spoke & Pedal in Kettle Bay.
    [2026-05-11] - Prefers invoices in NZD.
    - Works with Ivo, who does the wheel builds.
    [2026-04-01] - Allergic to penicillin.
    ```
    """

    @State private var fixture = Fixture()

    var body: some View {
        NavigationStack {
            MemoryView(model: fixture.makeModel())
        }
        .background(OGTheme.canvas.ignoresSafeArea())
    }

    @MainActor
    final class Fixture {
        let folder: URL
        let memory: SemanticMemoryStore
        let brain: BrainStore
        let services: MemoryFactServices
        /// Plan NZ P3: the tours and projects made in this run, and their documents, in the same
        /// temporary folder; never the app's own personas or documents.
        let documents: DocumentStore
        private(set) var madeProjects: [Persona] = []
        /// Plan NZ P6: the tours already here, with `-OGUITestAssistantImportTours`.
        private(set) var plantedTours: [Persona] = []

        init() {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("UITestAssistantImport-\(UUID().uuidString)", isDirectory: true)
            let memoryFolder = folder.appendingPathComponent("memory", isDirectory: true)
            let brainFolder = folder.appendingPathComponent("brain", isDirectory: true)
            let documentsFolder = folder.appendingPathComponent("documents", isDirectory: true)
            for made in [memoryFolder, brainFolder, documentsFolder] {
                try? FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
            }
            memory = SemanticMemoryStore(directory: memoryFolder)
            brain = BrainStore(directory: brainFolder)
            documents = DocumentStore(directory: documentsFolder)
            var erasure = SubjectErasureCoordinator.Stores()
            erasure.semanticMemory = memory
            services = MemoryFactServices(stores: MemoryFactStores(semantic: memory, brain: brain),
                                          coordinator: SubjectErasureCoordinator(stores: erasure))
            if UITestSupport.isSet(.assistantImportTours) { plantedTours = UITestAssistantImport.tours(now: Date()) }
        }

        /// The tours a trip may join: the planted ones, then those made in this run (the newest last).
        var tours: TourJoinStore {
            let documents = documents
            return TourJoinStore(
                personas: { [weak self] in (self?.plantedTours ?? []) + (self?.madeProjects ?? []) },
                addDocuments: { bundled, personaId in
                    var saved: [String: String] = [:]
                    for document in bundled {
                        guard let id = document.id,
                              let ref = await documents.ingest(name: document.name, text: document.text,
                                                               sourceType: document.sourceType, namespace: personaId)
                        else { continue }
                        saved[id] = ref.id
                    }
                    return saved
                },
                removeDocuments: { ids in ids.forEach { documents.forget(documentId: $0) } },
                saveTour: { [weak self] plan, personaId in
                    guard let self else { return }
                    if let index = plantedTours.firstIndex(where: { $0.id == personaId }) {
                        plantedTours[index].tour = plan
                    } else if let index = madeProjects.firstIndex(where: { $0.id == personaId }) {
                        madeProjects[index].tour = plan
                    }
                })
        }

        func makeModel() -> MemoryScreenModel {
            let model = services.makeScreenModel()
            // The fixture's own stores, whatever the simulator's settings were left as.
            model.importSession?.availability = { .available }
            model.importSession?.initialPaste = UITestAssistantImport.paste
            model.importSession?.fixtureExport = UITestAssistantImport.export(now: Date())
            // No model is offered: the fixture's trip has its stops in its headings.
            let documents = documents
            model.importSession?.projectMaker = AssistantImportProjectMaker(
                make: { [weak self] bundle in
                    await ProjectExporter.importBundle(bundle, into: documents,
                                                       addPersona: { self?.madeProjects.append($0) })
                },
                modelId: { "" },
                modelAvailability: { .refused(.noModel) },
                askModel: nil,
                tours: tours)
            return model
        }
    }

    // MARK: - The invented export (P2)

    /// The trip, project and filler titles the UI test looks for.
    static let upcomingTripTitle = "Quillhaven coast ride"
    static let oldTripTitle = "Vellastra rail week"
    /// A trip planned over two conversations, listed as one row named after the place.
    static let sharedTripPlace = "Fenmarrow"
    static let revisitedProjectTitle = "Workshop layout"
    static let sharedProjectTitle = "Tubeless setup"

    // MARK: - Tours already here (P6)

    /// The planted tours' names, as the UI test looks for them.
    static let importedTourName = "Fenmarrow weekend"
    static let ownTourName = "Island hop"
    static let receivedTourName = "Tour from a friend"
    static let signedTourName = "Signed harbour walk"

    /// Four tours: one an earlier import made of the Fenmarrow trip's plan (so the trip is
    /// suggested to join it, adding the other conversation), one made by hand whose dated stops
    /// overlap the Quillhaven ride, one received from a tour file and one signed (neither may be
    /// joined). Every name is invented.
    static func tours(now: Date) -> [Persona] {
        let day: TimeInterval = 86_400
        var imported = Persona.makeTour(named: importedTourName, modelId: "")
        imported.tour = TourPlan(stops: [TourStop(title: "Day 1: Fenmarrow"), TourStop(title: "Day 2: Brackwyn")])
        imported.tour?.assistantImport = TourImportRecord(
            destinations: ["fenmarrow"],
            conversations: [TourImportRecord.Conversation(assistant: "chatGPT", id: "invented-fenmarrow-plan")])
        var own = Persona.makeTour(named: ownTourName, modelId: "")
        own.tour = TourPlan(stops: [TourStop(title: "Lowmere", date: now.addingTimeInterval(59 * day)),
                                    TourStop(title: "Thistlewick", date: now.addingTimeInterval(61 * day))])
        var received = Persona.makeTour(named: receivedTourName, modelId: "")
        received.tour?.receivedOn = now.addingTimeInterval(-2 * day)
        var signed = Persona.makeTour(named: signedTourName, modelId: "")
        signed.tour?.provenance = TourProvenance(issuer: "Invented Guides", tourId: "invented-signed", revision: 1,
                                                 validForSeconds: nil, activatedAt: now, lastSeenAt: now)
        return [received, signed, imported, own]
    }

    /// A ChatGPT export, dated around `now`: a trip planned for two months ahead, one from two
    /// years ago (each with a hotel twice and a way of getting there, P2's trip gate), one planned
    /// over two conversations about six weeks ago, a conversation come back to on five days, two
    /// with one title, filler, and the custom instructions in one conversation. Every word is invented.
    static func export(now: Date) -> Data {
        let day: TimeInterval = 86_400
        let iso = Date.ISO8601FormatStyle().year().month().day()
        let tripStart = now.addingTimeInterval(60 * day)
        let tripDays = (0..<3).map { iso.format(tripStart.addingTimeInterval(Double($0) * day)) }
        let conversations: [[String: Any]] = [
            conversation(title: "Invoice wording", at: now.addingTimeInterval(-30 * day), turns: [
                ("user", "How do I word a late fee on an invoice?", 0),
                ("assistant", "Say it plainly: the fee, the date it applies and how to avoid it.", 0),
            ], instructions: true),
            conversation(title: upcomingTripTitle, id: "invented-quillhaven", at: now.addingTimeInterval(-5 * day), turns: [
                ("user", "Plan three days riding from Kettle Bay to Quillhaven, a hotel each night and the ferry back.", 0),
                ("assistant", """
                Here is an itinerary.
                \(tripDays[0]): Kettle Bay to Morrowdeep
                Ride the coast road and check in at the harbour hotel in Morrowdeep.
                \(tripDays[1]): Morrowdeep to Quillhaven
                A short day through Okerridge.
                \(tripDays[2]): Quillhaven
                Take the train back to Kettle Bay; book tickets ahead.
                """, 0),
            ]),
            conversation(title: oldTripTitle, at: now.addingTimeInterval(-730 * day), turns: [
                ("user", "A week by train from Vellastra with my bike, and a hotel each night.", 0),
                ("assistant", """
                Day 1: Vellastra
                Collect the rail pass and check in at the hotel.
                Day 2: Vellastra to Thistlewick
                Day 3: Thistlewick to Okerridge
                """, 0),
            ]),
            conversation(title: "Fenmarrow weekend plan", id: "invented-fenmarrow-plan", at: now.addingTimeInterval(-45 * day), turns: [
                ("user", "Two days in Fenmarrow with the bikes, and a hotel near the ferry.", 0),
                ("assistant", """
                Day 1: Fenmarrow
                Leave the bikes at the hotel and walk the weir.
                Day 2: Brackwyn
                Ride the river path, then the ferry home from Fenmarrow.
                """, 0),
            ]),
            conversation(title: "Where to eat in Fenmarrow", id: "invented-fenmarrow-food", at: now.addingTimeInterval(-40 * day), turns: [
                ("user", "Somewhere near the hotel in Fenmarrow, after the ferry from Lowmere?", 0),
                ("assistant", "The mill by the hotel, or the bakery on the road to Brackwyn.", 0),
            ]),
            conversation(title: revisitedProjectTitle, at: now.addingTimeInterval(-40 * day),
                         turns: (0..<5).flatMap { visit -> [(String, String, Double)] in
                             [("user", "More thoughts on the bench and the stand.", Double(visit * 6)),
                              ("assistant", "Keep the stand near the door and the bench under the window.", Double(visit * 6))]
                         }),
            conversation(title: sharedProjectTitle, at: now.addingTimeInterval(-20 * day), turns: [
                ("user", "Which sealant suits gravel tyres?", 0),
                ("assistant", "A latex sealant, topped up every few months.", 0),
            ]),
            conversation(title: sharedProjectTitle, id: "invented-tubeless-setup-2", at: now.addingTimeInterval(-10 * day), turns: [
                ("user", "The valve keeps clogging.", 0),
                ("assistant", "Pull the core and clear it with a spoke.", 0),
            ]),
            conversation(title: "Chain wear", at: now.addingTimeInterval(-3 * day), turns: [
                ("user", "When should a chain be replaced?", 0),
                ("assistant", "At about half a percent of stretch on a checker.", 0),
            ]),
        ]
        let json = (try? JSONSerialization.data(withJSONObject: conversations, options: [.sortedKeys])) ?? Data()
        return StoredZipWriter.zip([(name: "conversations.json", data: json),
                                    (name: "chat.html", data: Data("<html></html>".utf8))])
    }

    /// One ChatGPT conversation: a chain of messages from the root, each turn `offset` days after
    /// `start`. With `instructions`, custom instructions open it.
    private static func conversation(title: String, id conversationId: String? = nil, at start: Date,
                                     turns: [(String, String, Double)],
                                     instructions: Bool = false) -> [String: Any] {
        var mapping: [String: Any] = [:]
        var parent: String?
        var nodes: [(String, [String: Any])] = []
        if instructions {
            nodes.append(("user", ["content_type": "user_editable_context",
                                   "user_profile": "Their words:\n```\nI run a bike repair shop in Kettle Bay.\n```",
                                   "user_instructions": "Their words:\n```\nKeep answers short.\n```"]))
        }
        for turn in turns {
            nodes.append((turn.0, ["content_type": "text", "parts": [turn.1],
                                   "time": start.timeIntervalSince1970 + turn.2 * 86_400]))
        }
        for (index, node) in nodes.enumerated() {
            let id = "n\(index)"
            var content = node.1
            let time = content.removeValue(forKey: "time") as? Double ?? start.timeIntervalSince1970
            mapping[id] = ["id": id, "parent": parent.map { $0 as Any } ?? NSNull(),
                           "message": ["author": ["role": node.0], "create_time": time, "content": content]]
            parent = id
        }
        let last = turns.map { start.timeIntervalSince1970 + $0.2 * 86_400 }.max() ?? start.timeIntervalSince1970
        return ["title": title, "create_time": start.timeIntervalSince1970, "update_time": last,
                "conversation_id": conversationId ?? "invented-\(title.lowercased().replacingOccurrences(of: " ", with: "-"))",
                "current_node": parent.map { $0 as Any } ?? NSNull(), "mapping": mapping]
    }
}
#endif
