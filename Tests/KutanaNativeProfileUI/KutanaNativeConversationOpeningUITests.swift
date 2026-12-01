import XCTest

final class KutanaNativeConversationOpeningUITests: XCTestCase {
    func testVisibleButtonOpensComposerWhileNetworkIsUnavailable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest", "-kutanaMarket", "-kutanaChatLatencyFixture", "-kutanaChatProfileFixture"]
        app.launch()
        let listing = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "kutana-market-listing-")).firstMatch
        for _ in 0..<7 where !listing.isHittable { app.swipeUp() }
        XCTAssertTrue(listing.waitForExistence(timeout: 10))
        XCTAssertTrue(listing.isHittable)
        listing.tap()
        let discuss = app.buttons["kutana-contact-listing-seller"]
        XCTAssertTrue(discuss.waitForExistence(timeout: 5))
        XCTAssertTrue(discuss.isHittable, "The seller CTA must be visible before any scrolling in the detail.")
        XCTAssertGreaterThanOrEqual(discuss.frame.height, 44)
        XCTAssertTrue(app.buttons["kutana-save-favorite"].isHittable)
        attach("01-discuter-avec-le-vendeur", app)
        discuss.tap()
        let field = app.textFields["kutana-chat-compose"]
        XCTAssertTrue(field.waitForExistence(timeout: 3), "A server response must not be required to render the conversation.")
        XCTAssertTrue(field.isEnabled)
        XCTAssertTrue(app.staticTexts["kutana-chat-recipient-role"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["kutana-chat-context-listing"].exists)
        XCTAssertEqual(app.staticTexts["kutana-chat-recipient-name"].label, "Camille de test")
        XCTAssertEqual(app.staticTexts["kutana-chat-recipient-role"].label, "Vendeur de l’annonce")
        XCTAssertFalse(app.buttons["kutana-chat-send"].isEnabled)
        XCTAssertFalse(app.buttons["Continuer avec Apple"].exists)
        XCTAssertFalse(app.staticTexts["Connexion en arrière-plan…"].exists)
        attach("02-conversation-ouverte", app)
        let starter = app.buttons["kutana-chat-suggestion-availability"]
        XCTAssertTrue(starter.waitForExistence(timeout: 5))
        starter.tap()
        XCTAssertTrue(String(describing: field.value).contains("cet article est toujours disponible"))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Toi : ")).firstMatch.exists)
        field.typeText(" Merci !")
        XCTAssertTrue(String(describing: field.value).contains("Merci"))
        attach("03-conversation-saisie", app)
        let send = app.buttons["kutana-chat-send"]
        XCTAssertTrue(send.isEnabled)
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        XCTAssertEqual(send.label, "Envoyer")
        send.tap()
        let pending = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "cet article est toujours disponible")).firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Lu"].exists)
        XCTAssertFalse(app.staticTexts["Reçu"].exists)
        attach("04-bulle-en-attente", app)
    }

    private func attach(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
