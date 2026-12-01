import XCTest

final class KutanaNativeTabNavigationUITests: XCTestCase {
    func testNativeTabsSwitchAndReselectWithoutChangingDestination() {
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest", "-kutanaMarket"]
        app.launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 12))

        for label in ["Favoris", "Emploi", "Messages", "Compte", "Annonces"] {
            let item = bar.buttons[label]
            XCTAssertTrue(item.waitForExistence(timeout: 5), label)
            let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: item)
            XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 10), .completed, label)
            item.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: item)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, label)
            if label == "Messages" {
                XCTAssertTrue(app.staticTexts["Tes conversations ici"].waitForExistence(timeout: 5))
            }
            item.tap()
            XCTAssertTrue(item.isSelected, label)
        }
    }
}
