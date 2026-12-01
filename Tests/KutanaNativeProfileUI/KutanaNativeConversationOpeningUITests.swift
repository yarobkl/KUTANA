import XCTest

final class KutanaNativeConversationOpeningUITests: XCTestCase {
    func testVisibleButtonOpensComposerWhileNetworkIsUnavailable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest", "-kutanaMarket", "-kutanaChatLatencyFixture"]
        app.launch()
        let listing = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "kutana-market-listing-")).firstMatch
        for _ in 0..<7 where !listing.isHittable { app.swipeUp() }
        XCTAssertTrue(listing.waitForExistence(timeout: 10))
        XCTAssertTrue(listing.isHittable)
        listing.tap()
        let discuss = app.buttons["kutana-contact-listing-seller"]
        for _ in 0..<7 where !discuss.isHittable { app.swipeUp() }
        XCTAssertTrue(discuss.isHittable)
        attach("01-discuter-avec-le-vendeur", app)
        discuss.tap()
        let field = app.descendants(matching: .any).matching(identifier: "kutana-chat-compose").firstMatch
        guard field.waitForExistence(timeout: 3) else {
            attach("ecran-apres-appui", app)
            XCTFail("Composer absent after tap: \(app.debugDescription)")
            return
        }
        XCTAssertTrue(field.isEnabled)
        XCTAssertFalse(app.buttons["kutana-chat-send"].isEnabled)
        XCTAssertFalse(app.buttons["Continuer avec Apple"].exists)
        attach("02-conversation-ouverte", app)
        field.tap()
        field.typeText("Bonjour, est-ce toujours disponible ?")
        XCTAssertTrue(String(describing: field.value).contains("Bonjour"))
        attach("03-conversation-saisie", app)
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
