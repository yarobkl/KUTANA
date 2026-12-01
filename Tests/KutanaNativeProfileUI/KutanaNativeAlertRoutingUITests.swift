import XCTest

final class KutanaNativeAlertRoutingUITests: XCTestCase {
    private func launch(market: Bool) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest", "-kutanaChatLatencyFixture",
                               "-kutanaNotificationRoutingFixture", "-kutanaChatProfileFixture"] + (market ? ["-kutanaMarket"] : [])
        app.launch()
        // Open each public home directly; the separate navigation suite tests tab taps.
        return app
    }

    private func openBell(_ app: XCUIApplication) {
        let bell = app.buttons["kutana-alert-inbox"]
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        for _ in 0..<4 where !bell.isHittable { app.swipeUp() }
        XCTAssertTrue(bell.isHittable)
        bell.tap()
    }

    func testBellOpensExactPrivateConversation() {
        let app = launch(market: true)
        let plus = app.buttons["kutana-create-listing"]
        let bell = app.buttons["kutana-alert-inbox"]
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        XCTAssertLessThan(bell.frame.midX, plus.frame.midX)
        let start = bell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = plus.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        start.press(forDuration: 0.06, thenDragTo: end)
        XCTAssertFalse(app.buttons["kutana-alert-A101B880-D032-4B58-B536-998468881001"].exists)
        XCTAssertTrue(plus.isHittable)
        openBell(app)
        let message = app.buttons["kutana-alert-A101B880-D032-4B58-B536-998468881001"]
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.tap()
        let field = app.textFields["kutana-chat-compose"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["kutana-chat-context-listing"].label,
                       "Annonce : Réfrigérateur · notification test")
        XCTAssertFalse(app.buttons["kutana-chat-send"].isEnabled)
    }

    func testBellOpensExactQuickApplication() {
        let app = launch(market: false)
        openBell(app)
        let application = app.buttons["kutana-alert-A101B880-D032-4B58-B536-998468881002"]
        XCTAssertTrue(application.waitForExistence(timeout: 10))
        application.tap()
        XCTAssertTrue(app.staticTexts["Amina de test"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Assistant commercial · test"].exists)
        XCTAssertFalse(app.textFields["kutana-chat-compose"].exists)
    }
}
