import XCTest

final class KutanaNativePublicationUITests: XCTestCase {
    private func launch(market: Bool, guest: Bool = false, delayed: Bool = false, photoIncident: Bool = false, receiptGate: Bool = false, rejected: Bool = false, ownListing: Bool = false, applicationFixture: Bool = false, applicationSend: Bool = false, quickApply: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaPublicationUITest"] + (market ? ["-kutanaMarket"] : []) + (guest ? ["-kutanaPublicationGuest"] : [])
        if delayed { app.launchArguments += ["-kutanaPublicationDelayed"] }
        if photoIncident { app.launchArguments += ["-kutanaPublicationPhotoIncident"] }
        if receiptGate { app.launchArguments += ["-kutanaPublicationReceiptGate"] }
        if rejected { app.launchArguments += ["-kutanaPublicationRejected"] }
        if ownListing { app.launchArguments += ["-kutanaOwnListingFixture", "-kutanaGalleryLifecycleQA"] }
        if applicationFixture { app.launchArguments += ["-kutanaApplicationPDFUITest"] }
        if applicationSend { app.launchArguments += ["-kutanaApplicationSendUITest"] }
        if quickApply { app.launchArguments += ["-kutanaQuickApplyUITest"] }
        app.launch()
        return app
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func bringIntoView(_ item: XCUIElement, in app: XCUIApplication) {
        let nav = app.navigationBars.firstMatch
        let minY = nav.frame.maxY + 12
        for _ in 0..<11 {
            if item.exists {
                let y = item.frame.midY
                let keyboard = app.keyboards.firstMatch
                let maxY = keyboard.exists ? keyboard.frame.minY - 15 : app.frame.maxY - 35
                if item.isHittable && y > minY && y < maxY { return }
                if y < minY {
                    nudge(app, down: true)
                    continue
                }
            }
            nudge(app, down: false)
        }
    }

    private func nudge(_ app: XCUIApplication, down: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: down ? 0.29 : 0.50))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: down ? 0.50 : 0.29))
        from.press(forDuration: 0.05, thenDragTo: to)
    }

    private func tap(_ item: XCUIElement, in app: XCUIApplication, scroll: Bool = false) {
        if scroll { bringIntoView(item, in: app) }
        XCTAssertTrue(item.waitForExistence(timeout: 8), "Missing \(item)")
        item.tap()
    }

    private func openSheet(triggerID: String, title: String, in app: XCUIApplication, scroll: Bool = false) {
        let button = app.buttons[triggerID].firstMatch
        let form = app.navigationBars[title]
        if scroll { bringIntoView(button, in: app) }
        let hittable = NSPredicate { _, _ in button.exists && button.isHittable }
        let ready = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: nil)], timeout: 15)
        if ready != .completed {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Publishing entry point: " + title
            screenshot.lifetime = .keepAlways
            add(screenshot)
            print("Publishing entry point not hittable: \(app.debugDescription)")
        }
        XCTAssertEqual(ready, .completed, "The button must be tappable before opening \(title)")
        button.tap()
        if !form.waitForExistence(timeout: 5), button.isHittable {
            // Hosted iPhone can transition its toolbar geometry after XCTest
            // calculated the first point. Do not retry if the form is open.
            button.tap()
        }
        XCTAssertTrue(form.waitForExistence(timeout: 8))
    }

    private func openJobForm(in app: XCUIApplication) {
        openSheet(triggerID: "kutana-open-job-publisher", title: "Publier une offre", in: app)
    }

    private func openListingForm(in app: XCUIApplication) {
        openSheet(triggerID: "kutana-create-listing", title: "Déposer une annonce", in: app)
    }

    private func assertPublishPill(_ item: XCUIElement, in app: XCUIApplication) {
        bringIntoView(item, in: app)
        XCTAssertTrue(item.isHittable)
        XCTAssertEqual(item.label, "Publier mon annonce")
        XCTAssertGreaterThanOrEqual(item.frame.height, 55.5)
        XCTAssertGreaterThan(item.frame.width, app.frame.width * 0.78)
    }

    private func assertPublicationProgress(_ stage: String, in app: XCUIApplication) {
        let marker = element("kutana-publication-\(stage)", in: app)
        XCTAssertTrue(marker.waitForExistence(timeout: 5), "The ring should stay visible during \(stage)")
        XCTAssertFalse(element("kutana-job-published", in: app).exists)
        XCTAssertFalse(element("kutana-listing-published", in: app).exists)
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
            tap(app.buttons["kutana-country-CM"], in: app)
            tap(city, in: app)
            tap(app.buttons["Yaoundé"].firstMatch, in: app)
            XCTAssertEqual(city.value as? String, "Yaoundé")
        }
        tap(country, in: app)
        tap(app.buttons["kutana-country-CG"], in: app)
        if changeCountry { XCTAssertEqual(city.value as? String, "Choisir") }
        tap(city, in: app)
        tap(app.buttons["Brazzaville"].firstMatch, in: app)
        enter("Moungali", at: "kutana-publication-district", in: app)
    }

    func testOfferOpensImmediatelyAndPublishesShortDraft() {
        let app = launch(market: false)
        openJobForm(in: app)
        selectLocation(in: app, changeCountry: true)
        enter("RH", at: "kutana-job-title", in: app)
        enter("AB", at: "kutana-job-company", in: app)
        enter("une semaine sur deux", at: "kutana-job-rhythm", in: app)
        enter("Poste RH.", at: "kutana-job-description", in: app)
        let publish = app.buttons["kutana-post-job"]
        assertPublishPill(publish, in: app)
        tap(publish, in: app)
        XCTAssertTrue(element("kutana-job-published", in: app).waitForExistence(timeout: 18))
        XCTAssertFalse(app.navigationBars["Aperçu"].exists)
        tap(app.buttons["Retour aux offres"].firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["kutana-jobs-title"].waitForExistence(timeout: 8))
    }

    func testDelayedCloudAcknowledgementDoesNotShowSuccessBeforeVerifiedRead() {
        let app = launch(market: false, delayed: true)
        openJobForm(in: app)
        selectLocation(in: app, changeCountry: false)
        enter("RH", at: "kutana-job-title", in: app)
        enter("AB", at: "kutana-job-company", in: app)
        enter("une semaine sur deux", at: "kutana-job-rhythm", in: app)
        enter("Poste RH.", at: "kutana-job-description", in: app)
        let publish = app.buttons["kutana-post-job"]
        assertPublishPill(publish, in: app)
        tap(publish, in: app)
        assertPublicationProgress("sending", in: app)
        tap(app.buttons["kutana-qa-release-publication"], in: app)
        XCTAssertTrue(element("kutana-publication-pending", in: app).waitForExistence(timeout: 18))
        XCTAssertFalse(element("kutana-job-published", in: app).exists)
        XCTAssertFalse(app.buttons["kutana-post-job"].exists)
        tap(app.buttons["kutana-check-publication"], in: app, scroll: true)
        assertPublicationProgress("checking", in: app)
        tap(app.buttons["kutana-qa-release-publication"], in: app)
        XCTAssertTrue(element("kutana-job-published", in: app).waitForExistence(timeout: 18))
        XCTAssertFalse(element("kutana-publication-pending", in: app).exists)
    }

    func testListingWritingKeepsDraftAndPublishesFromSameScreen() {
        let app = launch(market: true, guest: true)
        openListingForm(in: app)
        selectLocation(in: app, changeCountry: false)
        enter("Radio", at: "kutana-listing-title", in: app)
        enter("500", at: "kutana-listing-price", in: app)
        enter("Bon état.", at: "kutana-listing-description", in: app)
        tap(app.buttons["kutana-apple-writing-assist"], in: app, scroll: true)
        tap(app.buttons["kutana-close-writing-suggestion"], in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Déposer une annonce"].exists)
        let title = app.textFields["kutana-listing-title"]
        if !title.exists {
            for _ in 0..<7 where !title.exists { nudge(app, down: true) }
        }
        XCTAssertEqual(title.value as? String, "Radio")
        let button = app.buttons["kutana-review-listing"]
        assertPublishPill(button, in: app)
        tap(button, in: app)
        tap(app.buttons["kutana-cancel-publication-login"], in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Déposer une annonce"].exists)
        tap(button, in: app, scroll: true)
        tap(app.buttons["kutana-guest-login-fixture"], in: app, scroll: true)
        XCTAssertFalse(element("kutana-listing-published", in: app).exists)
        tap(button, in: app, scroll: true)
        XCTAssertTrue(element("kutana-listing-published", in: app).waitForExistence(timeout: 18))
        XCTAssertFalse(app.navigationBars["Aperçu"].exists)
        tap(app.buttons["Retour aux annonces"].firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["kutana-market-title"].waitForExistence(timeout: 8))
    }

    func testMarketplaceTwoPhotosRemainOrderedWhileCheckingPublication() {
        let app = launch(market: true, photoIncident: true, receiptGate: true)
        openListingForm(in: app)
        XCTAssertTrue(app.staticTexts["Photo principale"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Photo 2"].exists)
        tap(app.buttons["kutana-review-listing"], in: app, scroll: true)
        assertPublicationProgress("sending", in: app)
        tap(app.buttons["kutana-qa-release-listing-publication"], in: app)
        XCTAssertTrue(element("kutana-publication-pending", in: app).waitForExistence(timeout: 18))
        XCTAssertFalse(element("kutana-listing-published", in: app).exists)
        XCTAssertFalse(app.buttons["kutana-review-listing"].exists)
        tap(app.buttons["kutana-check-publication"], in: app, scroll: true)
        assertPublicationProgress("checking", in: app)
        tap(app.buttons["kutana-qa-release-listing-publication"], in: app)
        XCTAssertTrue(element("kutana-listing-published", in: app).waitForExistence(timeout: 18))
        let cover = app.staticTexts["Photo principale"]
        for _ in 0..<7 where !cover.exists { nudge(app, down: true) }
        XCTAssertTrue(cover.exists)
        XCTAssertTrue(app.staticTexts["Photo 2"].exists)
    }

    func testRejectedListingStopsTheRingAndKeepsDraftWithoutSuccess() {
        let app = launch(market: true, photoIncident: true, rejected: true)
        openListingForm(in: app)
        XCTAssertTrue(app.staticTexts["Photo principale"].waitForExistence(timeout: 8))
        let publish = app.buttons["kutana-review-listing"]
        tap(publish, in: app, scroll: true)
        assertPublicationProgress("sending", in: app)
        XCTAssertTrue(app.staticTexts["iCloud a refusé la publication. Vérifie ton compte et réessaie."].waitForExistence(timeout: 18))
        XCTAssertFalse(element("kutana-publication-sending", in: app).exists)
        XCTAssertFalse(element("kutana-publication-checking", in: app).exists)
        XCTAssertFalse(element("kutana-listing-published", in: app).exists)
        XCTAssertTrue(publish.exists)
        let title = app.textFields["kutana-listing-title"]
        for _ in 0..<7 where !title.exists { nudge(app, down: true) }
        XCTAssertEqual(title.value as? String, "TEST")
    }

    func testSavedListingShowsCatalogueCardAndOpensItsFullDetail() {
        let app = launch(market: true, ownListing: true)
        let id = "00000000-0000-4000-8000-00000000000B"
        let quick = app.buttons["kutana-quick-favorite-\(id)"]
        let saveLabel = "Enregistrer Réfrigérateur 250 L d’occasion en favori"
        let removeLabel = "Retirer Réfrigérateur 250 L d’occasion des favoris"
        bringIntoView(quick, in: app)
        XCTAssertTrue(quick.waitForExistence(timeout: 8))
        if quick.label == removeLabel { quick.tap() }
        XCTAssertEqual(quick.label, saveLabel)
        quick.tap()
        XCTAssertEqual(quick.label, removeLabel)
        tap(app.tabBars.buttons["Favoris"].firstMatch, in: app)
        let card = app.buttons["kutana-favorite-item-\(id)"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(card.label.contains("Réfrigérateur 250 L d’occasion"))
        XCTAssertTrue(card.label.contains("FCFA"))
        XCTAssertTrue(card.label.contains("Brazzaville"))
        XCTAssertTrue(card.label.contains("Électroménager"))
        tap(card, in: app)
        XCTAssertTrue(app.navigationBars["Détails"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Réfrigérateur 250 L d’occasion"].exists)
        let settledGallery = app.buttons["kutana-open-photo-0"]
        XCTAssertTrue(settledGallery.waitForExistence(timeout: 10))
        XCTAssertEqual(settledGallery.label, "Ouvrir la photo 1 sur 2")
        tap(settledGallery, in: app)
        tap(app.buttons["kutana-close-photo-album"], in: app)
        let description = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Mise en marche possible")).firstMatch
        bringIntoView(description, in: app)
        XCTAssertTrue(description.exists)
        let ownNotice = element("kutana-own-listing", in: app)
        bringIntoView(ownNotice, in: app)
        XCTAssertTrue(ownNotice.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["kutana-contact-listing-seller"].exists)
        let favorite = app.buttons["kutana-save-favorite"]
        XCTAssertTrue(favorite.isHittable)
        XCTAssertEqual(favorite.label, "Favori enregistré")
        favorite.tap()
        XCTAssertEqual(favorite.label, "Enregistrer en favori")
        bringIntoView(settledGallery, in: app)
        XCTAssertTrue(settledGallery.exists)
        XCTAssertFalse(element("kutana-listing-gallery-loading", in: app).exists)
    }

    func testGuestSeesSignInGuidanceOnJobDetail() {
        let app = launch(market: false, guest: true)
        let offer = element("kutana-job-00000000-0000-4000-8000-000000000001", in: app)
        tap(offer, in: app, scroll: true)
        XCTAssertTrue(app.navigationBars["Détails"].waitForExistence(timeout: 8))
        let guidance = element("kutana-application-sign-in-hint", in: app)
        bringIntoView(guidance, in: app)
        XCTAssertTrue(guidance.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["kutana-application-confirm"].exists)
    }

    func testSyntheticPDFStaysLocallyVerifiedWhenApplyingToOwnOfferIsBlocked() {
        let app = launch(market: false, applicationFixture: true)
        let offer = element("kutana-job-00000000-0000-4000-8000-000000000001", in: app)
        tap(offer, in: app, scroll: true)
        openSheet(triggerID: "kutana-open-application", title: "Postuler", in: app, scroll: true)
        tap(app.buttons["kutana-application-import-cv"], in: app)
        let document = element("kutana-application-local-pdf", in: app)
        XCTAssertTrue(document.waitForExistence(timeout: 8))
        let visibleDocumentText = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "PDF vérifié sur cet iPhone")).firstMatch
        XCTAssertTrue(document.label.contains("PDF vérifié sur cet iPhone") || visibleDocumentText.exists)
        let outcome = element("kutana-application-status", in: app)
        XCTAssertTrue(outcome.waitForExistence(timeout: 8))
        XCTAssertTrue(outcome.label.contains("C’est ton offre"))
        XCTAssertTrue(outcome.label.contains("Aucun CV n’a été envoyé"))
        XCTAssertFalse(app.buttons["kutana-application-confirm"].exists)
        XCTAssertFalse(app.buttons["kutana-application-share"].exists)
        XCTAssertEqual(app.buttons["kutana-application-import-cv"].label, "Remplacer le CV")
    }

    func testVerifiedPDFShowsProminentSendButtonAndRequiresIntent() {
        let app = launch(market: false, applicationFixture: true, applicationSend: true)
        tap(element("kutana-job-00000000-0000-4000-8000-000000000001", in: app), in: app, scroll: true)
        let apply = app.buttons["kutana-open-application"]
        XCTAssertTrue(apply.waitForExistence(timeout: 8))
        XCTAssertTrue(apply.isHittable, "Apply must be visible immediately, without scrolling the detail.")
        XCTAssertGreaterThanOrEqual(apply.frame.height, 44)
        captureApplication("fiche-postuler-visible", app)
        openSheet(triggerID: "kutana-open-application", title: "Postuler", in: app)
        XCTAssertFalse(app.buttons["kutana-application-confirm"].exists)
        let choose = app.buttons["kutana-application-import-cv"]
        XCTAssertTrue(choose.waitForExistence(timeout: 8))
        XCTAssertTrue(choose.isHittable)
        XCTAssertGreaterThanOrEqual(choose.frame.height, 44)
        captureApplication("choisir-le-cv-visible", app)
        tap(choose, in: app)
        let send = app.buttons["kutana-application-confirm"]
        XCTAssertTrue(send.waitForExistence(timeout: 8))
        XCTAssertTrue(send.label.contains("Envoyer ma candidature"))
        captureApplication("candidature-avec-cv", app)
        XCTAssertTrue(send.isHittable)
        XCTAssertGreaterThanOrEqual(send.frame.height, 44)
        send.tap()
        let confirm = app.buttons["Préparer l’envoi privé"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        let status = element("kutana-application-status", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        XCTAssertTrue(status.label.contains("aucun CV n’a été envoyé"))
    }

    func testQuickApplicationUsesProfileAndRequiresPhoneWithoutCV() {
        let app = launch(market: false, applicationFixture: true, quickApply: true)
        tap(element("kutana-job-00000000-0000-4000-8000-000000000001", in: app), in: app, scroll: true)
        tap(app.buttons["kutana-open-application"], in: app, scroll: true)
        let option = app.buttons["Candidature rapide"]
        XCTAssertTrue(option.waitForExistence(timeout: 8))
        captureApplication("choix-candidature", app)
        option.tap()
        let phone = app.textFields["kutana-quick-phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Camille Exemple"].exists)
        captureApplication("candidature-rapide", app)
        XCTAssertFalse(app.buttons["kutana-application-import-cv"].exists)
        let send = app.buttons["kutana-quick-send"]
        XCTAssertFalse(send.isEnabled)
        phone.tap()
        phone.typeText("99999999")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(element("kutana-quick-status", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element("kutana-quick-status", in: app).label.contains("aucune candidature envoyée"))
        XCTAssertFalse(element("kutana-application-send-confirmed", in: app).exists)
    }

    private func captureApplication(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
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

