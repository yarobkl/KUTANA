import XCTest

final class KutanaNativeWelcomeUITests: XCTestCase {
    func testGuestSeesBilingualWelcomeCanSkipAndOpenGuideFromAccount() {
        continueAfterFailure = false
        let app = launchAsGuest()
        let title = app.staticTexts["kutana-welcome-title"]
        let skip = app.buttons["kutana-welcome-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20))
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.label, "Bienvenue sur LUKA")
        XCTAssertEqual(app.staticTexts["kutana-welcome-lingala"].label, "MBOTE BOYE MALAMU")
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "LUKA-accueil-bilingue-premier-lancement"
        capture.lifetime = .keepAlways
        add(capture)
        XCTAssertTrue(app.staticTexts["Tu peux explorer sans compte."].exists)
        skip.tap()
        XCTAssertTrue(app.staticTexts["kutana-market-title"].waitForExistence(timeout: 10))
        XCTAssertFalse(title.exists)
        app.terminate()
        app.launch()
        let account = app.tabBars.buttons["Compte"]
        XCTAssertTrue(account.waitForExistence(timeout: 20))
        waitForHittable(account)
        XCTAssertFalse(title.exists)
        XCTAssertFalse(app.staticTexts["kutana-welcome-lingala"].exists)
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
        XCTAssertTrue(app.staticTexts["kutana-market-title"].waitForExistence(timeout: 10))
        XCTAssertTrue(start.waitForNonExistence(timeout: 10))
        app.terminate()
        app.launch()
        let account = app.tabBars.buttons["Compte"]
        waitForHittable(account)
        XCTAssertFalse(app.staticTexts["kutana-welcome-title"].exists)
        XCTAssertFalse(start.exists)
        account.tap()
        XCTAssertTrue(app.navigationBars["Compte"].waitForExistence(timeout: 10))
    }

    private func waitForHittable(_ element: XCUIElement) {
        // Wait for the native catalogue and account tab.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            element.exists && element.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
    }

    private func launchAsGuest() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaMarket"]
        app.launchEnvironment = ["KUTANA_WELCOME_UI_TEST": UUID().uuidString]
        app.launch()
        return app
    }
}
