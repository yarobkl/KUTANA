import XCTest

final class KutanaNativeWelcomeUITests: XCTestCase {
    func testGuestSeesWelcomeCanSkipAndCanReplayFromAccount() {
        continueAfterFailure = false
        let app = launchAsGuest()
        let title = app.staticTexts["kutana-welcome-title"]
        let skip = app.buttons["kutana-welcome-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20))
        XCTAssertEqual(title.label, "Bienvenue sur KUTANA !")
        XCTAssertTrue(app.staticTexts["Tu peux explorer sans compte."].exists)
        skip.tap()
        XCTAssertTrue(app.navigationBars["Annonces"].waitForExistence(timeout: 10))
        XCTAssertFalse(title.exists)
        app.terminate()
        app.launch()
        let account = app.tabBars.buttons["Compte"]
        XCTAssertTrue(account.waitForExistence(timeout: 20))
        XCTAssertTrue(account.isHittable)
        XCTAssertFalse(title.exists)
        account.tap()
        let guide = app.descendants(matching: .any)["kutana-welcome-open-guide"].firstMatch
        for _ in 0..<4 where !guide.isHittable { app.swipeUp() }
        guide.tap()
        XCTAssertTrue(app.navigationBars["Guide KUTANA"].waitForExistence(timeout: 8))
    }

    func testStartClosesWelcomeAndItDoesNotReturnOnRelaunch() {
        continueAfterFailure = false
        let app = launchAsGuest()
        let start = app.buttons["kutana-welcome-finish"]
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        start.tap()
        XCTAssertTrue(app.navigationBars["Annonces"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Annonces"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.tabBars.buttons["Annonces"].isHittable)
        XCTAssertFalse(start.exists)
    }

    private func launchAsGuest() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaMarket"]
        app.launchEnvironment = ["KUTANA_WELCOME_UI_TEST": UUID().uuidString]
        app.launch()
        return app
    }
}
