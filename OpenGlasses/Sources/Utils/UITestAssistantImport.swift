#if DEBUG
import SwiftUI

/// Plan NZ P1 — the shipping Memory screen over stores made for the UI-test run only, with an
/// invented answer from an old assistant already in the import screen's paste box.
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

        init() {
            folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("UITestAssistantImport-\(UUID().uuidString)", isDirectory: true)
            let memoryFolder = folder.appendingPathComponent("memory", isDirectory: true)
            let brainFolder = folder.appendingPathComponent("brain", isDirectory: true)
            for made in [memoryFolder, brainFolder] {
                try? FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
            }
            memory = SemanticMemoryStore(directory: memoryFolder)
            brain = BrainStore(directory: brainFolder)
            var erasure = SubjectErasureCoordinator.Stores()
            erasure.semanticMemory = memory
            services = MemoryFactServices(stores: MemoryFactStores(semantic: memory, brain: brain),
                                          coordinator: SubjectErasureCoordinator(stores: erasure))
        }

        func makeModel() -> MemoryScreenModel {
            let model = services.makeScreenModel()
            // The fixture's own stores, whatever the simulator's settings were left as.
            model.importSession?.availability = { .available }
            model.importSession?.initialPaste = UITestAssistantImport.paste
            return model
        }
    }
}
#endif
