import XCTest

/// Plan NN P1: a subscriber with no vault sets one up, keeps it with *Not now*, and it becomes the
/// vault for new jobs. The rows, the steps and the vault are the shipping ones (`UITestVaultSetup`).
final class VaultSetupUITests: AccessibilityAuditCase {

    private func openSetup(size: String? = nil) -> XCUIApplication {
        let app = launch([.configured, .vaultSetup], contentSizeCategory: size)
        let start = app.buttons["jobVault.setUp"]
        awaitScreen(start, named: "Set up your first vault")
        XCTAssertTrue(app.buttons["jobVault.reference"].exists)
        start.tap()
        return app
    }

    private func tap(_ element: XCUIElement, in app: XCUIApplication, _ name: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "No \(name)")
        for _ in 0..<6 where !element.isHittable { app.swipeUp() }
        element.tap()
    }

    func testSetUpAVaultAndKeepItWithNoManual() {
        let app = openSetup()
        let next = app.buttons["vaultSetup.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertFalse(next.isEnabled, "no trade is chosen for the user")

        tap(app.buttons["vaultSetup.trade.hvac_r"], in: app, "HVAC-R")
        next.tap()
        let name = app.textFields["vaultSetup.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        let typed = (name.value as? String) ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count) + "Fixture Setup Vault")
        next.tap()
        tap(app.buttons["vaultSetup.create"], in: app, "Create")

        let finish = app.buttons["vaultSetup.finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 15))
        XCTAssertEqual(finish.label, "Not now")
        XCTAssertTrue(app.descendants(matching: .any)["vaultAuthoring.addManual"].exists)
        finish.tap()

        let settled = app.staticTexts["vaultSetup.settled"]
        awaitScreen(settled, named: "The vault for new jobs", timeout: 15)
        XCTAssertEqual(settled.label, "Fixture Setup Vault")
        XCTAssertFalse(app.buttons["jobVault.setUp"].exists)
    }

    func testCancellingLeavesNoVault() {
        let app = openSetup()
        tap(app.buttons["vaultSetup.trade.general"], in: app, "General")
        app.buttons["vaultSetup.next"].tap()
        tap(app.buttons["vaultSetup.back"], in: app, "Back")
        tap(app.buttons["vaultSetup.cancel"], in: app, "Cancel")
        XCTAssertTrue(app.buttons["jobVault.setUp"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["vaultSetup.settled"].exists)
    }

    func testSetupPassesTheAuditAtTheLargestTextSize() {
        let app = openSetup(size: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertTrue(app.buttons["vaultSetup.next"].waitForExistence(timeout: 10))
        audit(app, screen: "Vault setup, trade, AX5")
        tap(app.buttons["vaultSetup.trade.general"], in: app, "General")
        app.buttons["vaultSetup.next"].tap()
        XCTAssertTrue(app.textFields["vaultSetup.name"].waitForExistence(timeout: 10))
        audit(app, screen: "Vault setup, name, AX5")
        app.buttons["vaultSetup.next"].tap()
        XCTAssertTrue(app.buttons["vaultSetup.create"].waitForExistence(timeout: 10))
        audit(app, screen: "Vault setup, equipment, AX5")
    }
}
