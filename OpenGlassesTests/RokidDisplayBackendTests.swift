import XCTest
@testable import OpenGlasses

@MainActor
final class RokidDisplayBackendTests: XCTestCase {
    func testNumberedChoicesAreValidOnlyForTheDisplayedScreen() async throws {
        let sdk = TestRokidClient()
        let backend = RokidDisplayBackend(session: sdk.makeSession())
        var selected: [String] = []
        backend.onItemSelected = { selected.append($0.itemID) }
        let screen = HUDScreen(title: "Check", lines: [HUDLine("Pressure")], items: [
            HUDItem(id: "low", label: "Below 20 psi") {},
            HUDItem(id: "ok", label: "20 psi or above") {}
        ])
        try await backend.send(screen: screen)
        guard case .open(let json) = sdk.operations.first else { return XCTFail("Missing HUD") }
        XCTAssertTrue(json.contains("2. 20 psi or above"))
        backend.selectItem(index: 0)
        backend.selectItem(index: 2)
        backend.selectItem(index: 3)
        try await backend.showContent(title: nil, body: "Ready", icon: .none)
        backend.selectItem(index: 1)
        XCTAssertEqual(selected, ["ok"])
        try await backend.send(screen: screen)
        sdk.connected = false
        sdk.onChange?()
        XCTAssertTrue(backend.currentItemIds.isEmpty)
        XCTAssertFalse(backend.isAvailable)
    }
}
