import XCTest

final class KutanaNativePublicationUITests: XCTestCase {
    private func launch(market: Bool, guest: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest"] + (market ? ["-kutanaMarket"] : []) + (guest ? ["-kutanaPublicationGuest"] : [])
        app.launch()
        return app
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func tap(_ item: XCUIElement, in app: XCUIApplication, scroll: Bool = false) {
        if scroll {
            for _ in 0..<6 where !item.isHittable { app.swipeUp() }
        }
        XCTAssertTrue(item.waitForExistence(timeout: 8), "Missing \(item)")
        item.tap()
    }

    private func enter(_ text: String, at id: String, in app: XCUIApplication) {
        let item = element(id, in: app)
        tap(item, in: app, scroll: true)
        item.typeText(text)
    }

    private func selectLocation(in app: XCUIApplication, changeCountry: Bool) {
        let country = element("kutana-publication-country", in: app)
        let city = element("kutana-publication-city", in: app)
        XCTAssertTrue(country.waitForExistence(timeout: 8))
        if changeCountry {
            tap(country, in: app)
            tap(app.staticTexts["Cameroun"].firstMatch, in: app)
            tap(city, in: app)
            tap(app.buttons["Yaoundé"].firstMatch, in: app)
            XCTAssertTrue(app.staticTexts["Yaoundé"].exists)
        }
        tap(country, in: app)
        tap(app.staticTexts["Congo-Brazzaville"].firstMatch, in: app)
        if changeCountry { XCTAssertFalse(app.staticTexts["Yaoundé"].exists) }
        tap(city, in: app)
        tap(app.buttons["Brazzaville"].firstMatch, in: app)
        enter("Moungali", at: "kutana-publication-district", in: app)
    }

    func testOfferOpensImmediatelyAndPublishesShortDraft() {
        let app = launch(market: false)
        tap(element("kutana-open-job-publisher", in: app), in: app)
        XCTAssertTrue(app.navigationBars["Publier une offre"].waitForExistence(timeout: 8))
        selectLocation(in: app, changeCountry: true)
        enter("RH", at: "kutana-job-title", in: app)
        enter("AB", at: "kutana-job-company", in: app)
        enter("une semaine sur deux", at: "kutana-job-rhythm", in: app)
        enter("Poste RH.", at: "kutana-job-description", in: app)
        let publish = app.buttons["kutana-post-job"]
        tap(publish, in: app, scroll: true)
        XCTAssertTrue(element("kutana-job-published", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars["Aperçu"].exists)
        tap(app.buttons["Retour aux offres"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["Emploi"].waitForExistence(timeout: 8))
    }

    func testListingWritingKeepsDraftAndPublishesFromSameScreen() {
        let app = launch(market: true, guest: true)
        tap(element("kutana-create-listing", in: app), in: app)
        XCTAssertTrue(app.navigationBars["Déposer une annonce"].waitForExistence(timeout: 8))
        selectLocation(in: app, changeCountry: false)
        enter("Radio", at: "kutana-listing-title", in: app)
        enter("500", at: "kutana-listing-price", in: app)
        enter("Bon état.", at: "kutana-listing-description", in: app)
        tap(app.buttons["kutana-apple-writing-assist"], in: app, scroll: true)
        tap(app.buttons["kutana-close-writing-suggestion"], in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Déposer une annonce"].exists)
        let title = app.textFields["kutana-listing-title"]
        for _ in 0..<4 where !title.isHittable { app.swipeDown() }
        XCTAssertEqual(title.value as? String, "Radio")
        let button = app.buttons["kutana-review-listing"]
        tap(button, in: app, scroll: true)
        tap(app.buttons["kutana-cancel-publication-login"], in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Déposer une annonce"].exists)
        tap(button, in: app, scroll: true)
        tap(app.buttons["kutana-guest-login-fixture"], in: app, scroll: true)
        XCTAssertFalse(element("kutana-listing-published", in: app).exists)
        tap(button, in: app, scroll: true)
        XCTAssertTrue(element("kutana-listing-published", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars["Aperçu"].exists)
        tap(app.buttons["Retour aux annonces"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["Annonces"].waitForExistence(timeout: 8))
    }

    func testMarketplaceStripScrollsToOtherAndFiltersPreviouslyStoredCategory() {
        let app = launch(market: true)
        let strip = element("kutana-market-category-strip", in: app)
        XCTAssertTrue(strip.waitForExistence(timeout: 12))
        let other = app.buttons["kutana-filter-Autres"]
        for _ in 0..<16 where !other.isHittable { strip.swipeLeft() }
        XCTAssertTrue(other.isHittable)
        XCTAssertEqual(other.label, "Autre")
        other.tap()
        XCTAssertTrue(app.staticTexts["Objet divers de recette"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Manette de recette"].exists)
    }
}
