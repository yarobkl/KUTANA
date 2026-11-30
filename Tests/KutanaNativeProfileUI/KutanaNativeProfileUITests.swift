import XCTest

final class KutanaNativeProfileUITests: XCTestCase {
    func testCreateEditAndReloadProfile() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaAccount"]
        app.launchEnvironment = ["KUTANA_PROFILE_UI_TEST": UUID().uuidString]
        app.launch()

        let entry = app.descendants(matching: .any)["kutana-edit-profile"].firstMatch
        let first = app.textFields["kutana-profile-given-name"]
        let last = app.textFields["kutana-profile-family-name"]
        let save = app.buttons["kutana-save-profile"]
        let photo = app.descendants(matching: .any)["kutana-profile-photo-picker"].firstMatch

        XCTAssertTrue(entry.waitForExistence(timeout: 20))
        entry.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertTrue(photo.exists)
        first.tap()
        first.typeText("Elise")
        last.tap()
        last.typeText("Ngoma")
        save.tap()

        expectProfile("Elise Ngoma", on: entry)
        entry.tap()
        XCTAssertTrue(last.waitForExistence(timeout: 6))
        XCTAssertEqual(first.value as? String, "Elise")
        XCTAssertEqual(last.value as? String, "Ngoma")
        last.tap()
        last.typeText("-Test")
        save.tap()
        expectProfile("Elise Ngoma-Test", on: entry)
        app.terminate()
        app.launch()
        expectProfile("Elise Ngoma-Test", on: entry)
    }

    private func expectProfile(_ name: String, on entry: XCUIElement) {
        let predicate = NSPredicate(format: "exists == true AND value == %@", name)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: entry)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 20), .completed)
    }
}
