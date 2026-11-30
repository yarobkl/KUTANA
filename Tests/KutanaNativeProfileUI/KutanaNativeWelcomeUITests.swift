import XCTest

final class KutanaNativeWelcomeUITests: XCTestCase {
    func testWelcomeAfterLoginCanBeSkippedAndReopened() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaAccount"]
        app.launchEnvironment = ["KUTANA_WELCOME_UI_TEST": UUID().uuidString]
        app.launch()

        let login = app.buttons["kutana-welcome-test-login"]
        let title = app.staticTexts["kutana-welcome-title"]
        XCTAssertTrue(login.waitForExistence(timeout: 20))
        XCTAssertFalse(title.exists)
        login.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        sleep(3) // Keep the first-login panel readable in the requested screen recording.
        let skip = app.buttons["kutana-welcome-skip"]
        if !skip.isHittable { app.swipeUp() }
        skip.tap()
        XCTAssertFalse(title.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(login.waitForExistence(timeout: 20))
        login.tap()
        XCTAssertFalse(title.exists)
        let guide = app.descendants(matching: .any)["kutana-welcome-open-guide"].firstMatch
        for _ in 0..<4 where !guide.isHittable { app.swipeUp() }
        guide.tap()
        XCTAssertTrue(app.navigationBars["Guide KUTANA"].waitForExistence(timeout: 8))
        sleep(3) // Hold the replayed guide on screen for the recording.
    }
}
