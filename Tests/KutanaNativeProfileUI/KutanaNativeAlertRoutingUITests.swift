import XCTest

final class KutanaNativeAlertRoutingUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest", "-kutanaChatLatencyFixture",
                               "-kutanaNotificationRoutingFixture", "-kutanaChatProfileFixture", "-kutanaAccount"]
        app.launch()
        // The alert-routing suite starts on Compte. A separate UI test verifies
        // tab switching; tapping during simulator startup can land at (-1,-1).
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
        let app = launch()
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
        let app = launch()
        openBell(app)
        let application = app.buttons["kutana-alert-A101B880-D032-4B58-B536-998468881002"]
        XCTAssertTrue(application.waitForExistence(timeout: 10))
        application.tap()
        XCTAssertTrue(app.staticTexts["Amina de test"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Assistant commercial · test"].exists)
        XCTAssertFalse(app.textFields["kutana-chat-compose"].exists)
    }
}
