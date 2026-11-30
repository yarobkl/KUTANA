import XCTest

final class KutanaNativeOwnedPublicationsUITests: XCTestCase {
    private func waitForHittable(_ element: XCUIElement) {
        let condition = NSPredicate { _, _ in element.exists && element.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: condition, object: nil)], timeout: 15), .completed)
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func show(_ item: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 where !item.isHittable { app.swipeUp() }
        XCTAssertTrue(item.waitForExistence(timeout: 8))
    }

    func testOwnedListingAndJobUseTheNativeDetailAndKeepApplicationsPrivate() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest", "-kutanaMyPublicationsUITest", "-kutanaAccount"]
        app.launch()
        let menu = element("kutana-my-publications", in: app)
        waitForHittable(menu)
        menu.tap()
        let ownerPage = app.navigationBars["Mes publications"]
        XCTAssertTrue(ownerPage.waitForExistence(timeout: 8))
        let ownerListing = element("kutana-my-listing-00000000-0000-4000-8000-00000000000B", in: app)
        waitForHittable(ownerListing)
        ownerListing.tap()
        XCTAssertTrue(app.navigationBars["Détails"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Réfrigérateur 250 L d’occasion"].exists)
        show(element("kutana-public-view-unavailable", in: app), in: app)
        XCTAssertTrue(element("kutana-public-favorites-unavailable", in: app).exists)
        XCTAssertFalse(element("kutana-private-imported-applications", in: app).exists)
        app.navigationBars["Détails"].buttons.firstMatch.tap()

        let ownerJob = element("kutana-my-job-00000000-0000-4000-8000-000000000001", in: app)
        waitForHittable(ownerJob)
        ownerJob.tap()
        XCTAssertTrue(app.navigationBars["Détails"].waitForExistence(timeout: 8))
        let privateCount = element("kutana-private-imported-applications", in: app)
        show(privateCount, in: app)
        XCTAssertEqual(privateCount.value as? String, "2")
        XCTAssertFalse(app.buttons["kutana-open-application"].exists)
        app.tabBars.buttons["Emploi"].tap()
        let publicJob = element("kutana-job-00000000-0000-4000-8000-000000000001", in: app)
        show(publicJob, in: app)
        waitForHittable(publicJob)
        publicJob.tap()
        XCTAssertTrue(app.navigationBars["Détails"].waitForExistence(timeout: 8))
        show(element("kutana-public-view-unavailable", in: app), in: app)
        XCTAssertFalse(element("kutana-private-imported-applications", in: app).exists)
    }
}
