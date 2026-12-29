import Combine
import Foundation

@MainActor
final class RokidDisplayBackend: GlassesDisplayBackend {
    var onItemSelected: ((LensPressToken) -> Void)?
    var onTransportError: ((Error) -> Void)?
    private let session: RokidSession
    /// The lens can be drawn again after a pause, a dropped link or a photo.
    var onReady: (() -> Void)?
    private var observations = Set<AnyCancellable>()
    private(set) var currentItemIds: [String] = []
    /// `HUDScreen.pressRevision` of that screen (Plan NC §2).
    private var currentRevision: UInt64 = 0
    private var showing = false

    init(session: RokidSession? = nil) {
        self.session = session ?? .shared
        self.session.ready.sink { [weak self] in self?.onReady?() }.store(in: &observations)
        self.session.invalidated.sink { [weak self] in
            guard let self, self.showing else { return }
            self.resetAfterError()
            self.onTransportError?(GlassesDisplayError.displayInUse)
        }.store(in: &observations)
    }

    var isAvailable: Bool { session.isConnected }

    func showContent(title: String?, body: String, icon: HUDIcon) async throws {
        try await session.display(RokidView(title: title ?? "", body: body))
        currentItemIds = []
        showing = true
    }

    func send(screen: HUDScreen) async throws {
        let choices = screen.items.enumerated().map { "\($0.offset + 1). \($0.element.label)" }
        let body = (screen.linesBeforeItems.map(\.text) + choices + screen.linesAfterItems.map(\.text)).joined(separator: "\n")
        try await session.display(RokidView(title: screen.title ?? "", body: body))
        currentItemIds = screen.items.map(\.id)
        currentRevision = screen.pressRevision
        showing = true
    }

    func clear() async throws {
        resetAfterError()
        try await session.clear()
    }

    func shutdown() async {
        // The camera may still need the link.
        try? await clear()
    }

    func resetAfterError() {
        showing = false
        currentItemIds = []
    }

    func selectItem(index: Int) {
        guard session.isConnected, index >= 1, index <= currentItemIds.count else { return }
        onItemSelected?(LensPressToken(revision: currentRevision, itemID: currentItemIds[index - 1]))
    }
}
