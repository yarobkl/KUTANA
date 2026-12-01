import XCTest

final class KutanaNativeNavigationVideoUITests: XCTestCase {
    func testCatalogueBellMessagesAndOwnedPublications() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest", "-kutanaMarket",
                               "-kutanaChatLatencyFixture", "-kutanaNotificationRoutingFixture",
                               "-kutanaChatProfileFixture", "-kutanaMyPublicationsUITest"]
        app.launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 20))

        func tap(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 10), element.debugDescription)
            let predicate = NSPredicate { _, _ in element.exists && element.isHittable }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 10), .completed)
            element.tap()
        }

        let bell = app.buttons["kutana-alert-inbox"]
        let plus = app.buttons["kutana-create-listing"]
        let filter = app.buttons["Catégorie"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        XCTAssertTrue(filter.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertLessThan(filter.frame.midX, bell.frame.midX)
        XCTAssertLessThan(bell.frame.midX, plus.frame.midX)
        XCTAssertTrue(bell.isHittable && plus.isHittable)
        let marketTitle = app.staticTexts["kutana-market-title"]
        let marketSearch = app.textFields["kutana-market-search"]
        XCTAssertTrue(marketTitle.exists && marketSearch.exists)
        XCTAssertLessThan(abs(marketTitle.frame.midY - bell.frame.midY), 16)
        XCTAssertLessThan(bell.frame.maxY, marketSearch.frame.minY)
        sleep(2)
        bell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.06, thenDragTo: plus.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        let message = app.buttons["kutana-alert-A101B880-D032-4B58-B536-998468881001"]
        XCTAssertFalse(message.exists)
        sleep(1)
        tap(bell)
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        sleep(2)
        // The inbox presents as a sheet; the dismiss action is labelled "Fermer".
        let close = app.buttons["Fermer"].firstMatch
        if close.exists && close.isHittable {
            close.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.09))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.82)))
        }

        tap(bar.buttons["Emploi"])
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        let jobsTitle = app.staticTexts["kutana-jobs-title"]
        let jobsSearch = app.textFields["kutana-jobs-search"]
        XCTAssertTrue(jobsTitle.exists && jobsSearch.exists)
        XCTAssertLessThan(abs(jobsTitle.frame.midY - bell.frame.midY), 16)
        XCTAssertLessThan(bell.frame.maxY, jobsSearch.frame.minY)
        sleep(2)
        tap(bar.buttons["Messages"])
        XCTAssertTrue(app.staticTexts["Tes conversations ici"].waitForExistence(timeout: 8))
        sleep(2)
        tap(bar.buttons["Favoris"])
        sleep(2)
        tap(bar.buttons["Compte"])
        XCTAssertFalse(app.staticTexts["Connecté avec Apple"].exists)
        sleep(2)
        let publications = app.descendants(matching: .any)["kutana-my-publications"].firstMatch
        for _ in 0..<4 where !publications.isHittable { app.swipeUp() }
        tap(publications)
        XCTAssertTrue(app.navigationBars["Mes publications"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["kutana-my-listing-00000000-0000-4000-8000-00000000000B"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["kutana-my-job-00000000-0000-4000-8000-000000000001"].firstMatch.exists)
        sleep(3)
    }
}
