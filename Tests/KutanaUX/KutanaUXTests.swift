import XCTest

final class KutanaUXTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ flags: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-kutanaVisualQA"] + flags
        app.launch()
        return app
    }

    func testContractFilterPersistsAfterOpeningAndClosingOffer() {
        let app = launch()
        let filter = app.buttons["kutana-filter-CDD"]
        XCTAssertTrue(filter.waitForExistence(timeout: 8))
        filter.tap()
        let rows = app.descendants(matching: .any)
        let logistics = rows["kutana-job-00000000-0000-4000-8000-000000000002"].firstMatch
        let clientele = rows["kutana-job-00000000-0000-4000-8000-000000000001"].firstMatch
        XCTAssertTrue(logistics.waitForExistence(timeout: 5))
        XCTAssertFalse(clientele.exists)
        logistics.tap()
        XCTAssertTrue(app.buttons["kutana-save-favorite"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Assistant logistique"].exists)
        XCTAssertFalse(clientele.exists)
    }

    func testListingComposerOffersNativePhotoSelection() {
        let app = launch(["-kutanaMarket"])
        let compose = app.buttons["kutana-create-listing"]
        XCTAssertTrue(compose.waitForExistence(timeout: 8))
        compose.tap()
        XCTAssertTrue(app.descendants(matching: .any)["kutana-add-listing-photos"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["kutana-review-listing"].exists)
        XCTAssertFalse(app.buttons["Publier"].exists)
    }

    func testListingPhotosCanBeReorderedAndRemoved() {
        let app = launch(["-kutanaMarket", "-kutanaPhotoFixture"])
        let compose = app.buttons["kutana-create-listing"]
        XCTAssertTrue(compose.waitForExistence(timeout: 8))
        compose.tap()
        let firstID = "00000000-0000-4000-8000-000000000015"
        let secondID = "00000000-0000-4000-8000-000000000016"
        let first = app.staticTexts["kutana-photo-label-" + firstID]
        let second = app.staticTexts["kutana-photo-label-" + secondID]
        XCTAssertTrue(first.waitForExistence(timeout: 7))
        XCTAssertEqual(first.label, "Photo principale")
        XCTAssertEqual(second.label, "Photo 2")
        app.buttons["kutana-photo-cover-" + secondID].tap()
        XCTAssertEqual(second.label, "Photo principale")
        app.buttons["kutana-photo-remove-" + firstID].tap()
        XCTAssertFalse(first.exists)
        XCTAssertEqual(second.label, "Photo principale")
    }

    func testListingReviewOpensAFullScreenAlbumAndReturnsToReview() {
        let app = launch(["-kutanaMarket", "-kutanaPhotoFixture", "-kutanaPhotoReviewFixture"])
        let compose = app.buttons["kutana-create-listing"]
        XCTAssertTrue(compose.waitForExistence(timeout: 8))
        compose.tap()
        let review = app.buttons["kutana-review-listing"]
        for _ in 0..<3 where !review.isHittable { app.swipeUp() }
        XCTAssertTrue(review.isHittable)
        review.tap()
        let album = app.buttons["kutana-open-photo-0"]
        XCTAssertTrue(album.waitForExistence(timeout: 8))
        album.tap()
        let close = app.buttons["kutana-close-photo-album"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(album.waitForExistence(timeout: 5))
    }

    func testQuickFavoriteAppearsInDedicatedTabAfterRelaunch() {
        let app = launch()
        let bookmark = app.buttons["kutana-quick-favorite-00000000-0000-4000-8000-000000000001"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 8))
        if bookmark.label.hasPrefix("Retirer") { bookmark.tap() }
        bookmark.tap()
        XCTAssertTrue(bookmark.label.hasPrefix("Retirer"))
        app.terminate()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaFavorites"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Favoris"].waitForExistence(timeout: 5))
        let saved = app.buttons["kutana-favorite-item-00000000-0000-4000-8000-000000000001"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        let detailBookmark = app.buttons["kutana-save-favorite"]
        XCTAssertTrue(detailBookmark.waitForExistence(timeout: 5))
        XCTAssertEqual(detailBookmark.label, "Favori enregistré")
        detailBookmark.tap()
        let unsaved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Enregistrer en favori"),
                                                object: detailBookmark)
        XCTAssertEqual(XCTWaiter.wait(for: [unsaved], timeout: 5), .completed)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Favoris"].waitForExistence(timeout: 5))
        XCTAssertFalse(saved.exists)
    }

    func testReportListingShowsPrivatePreviewWithoutSending() {
        let app = launch(["-kutanaMarket", "-kutanaDetail"])
        let actions = app.buttons["kutana-detail-actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        actions.tap()
        let report = app.buttons["Signaler"]
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        report.tap()
        XCTAssertTrue(app.navigationBars["Signaler"].waitForExistence(timeout: 5))
        let review = app.buttons["kutana-report-review"]
        XCTAssertFalse(review.isEnabled)
        let reason = app.descendants(matching: .any)["kutana-report-reason"].firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        reason.tap()
        let option = app.buttons["Information trompeuse"]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        XCTAssertTrue(review.isEnabled)
        review.tap()
        XCTAssertTrue(app.staticTexts["kutana-report-not-sent"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Envoyer"].exists)
    }

    func testAccountHelpIsSeparateFromListingReports() {
        let app = launch()
        let account = app.tabBars.buttons["Compte"]
        XCTAssertTrue(account.waitForExistence(timeout: 8))
        account.tap()
        let help = app.buttons["kutana-account-help"]
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        XCTAssertTrue(app.navigationBars["Aide"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Envoyer"].exists)
    }

    func testMarketplaceContactUsesEditableAvailabilityQuestion() {
        let app = launch(["-kutanaMarket", "-kutanaDetail", "-kutanaListingContact"])
        let contact = app.buttons["kutana-private-contact"]
        XCTAssertTrue(contact.waitForExistence(timeout: 8))
        for _ in 0..<3 where !contact.isHittable { app.swipeUp() }
        contact.tap()
        XCTAssertTrue(app.navigationBars["Contacter le vendeur"].waitForExistence(timeout: 5))
        let field = app.descendants(matching: .any)["kutana-contact-message"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue((field.value as? String)?.contains("toujours disponible") == true)
        app.buttons["kutana-contact-review"].tap()
        XCTAssertTrue(app.staticTexts["kutana-contact-not-sent"].waitForExistence(timeout: 5))
    }

    func testJobFollowUpRequiresPriorApplication() {
        let app = launch(["-kutanaDetail"])
        XCTAssertTrue(app.buttons["kutana-save-favorite"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["kutana-private-contact"].exists)
        app.terminate()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaDetail", "-kutanaAppliedContact"]
        app.launch()
        let relaunch = app.buttons["kutana-private-contact"]
        XCTAssertTrue(relaunch.waitForExistence(timeout: 8))
        for _ in 0..<3 where !relaunch.isHittable { app.swipeUp() }
        relaunch.tap()
        XCTAssertTrue(app.navigationBars["Relancer ma candidature"].waitForExistence(timeout: 5))
    }

    func testNotificationPreferencesExposesSeparateTopics() {
        let app = launch()
        let account = app.tabBars.buttons["Compte"]
        XCTAssertTrue(account.waitForExistence(timeout: 8))
        account.tap()
        let preferences = app.descendants(matching: .any)["kutana-notification-settings"].firstMatch
        XCTAssertTrue(preferences.waitForExistence(timeout: 5))
        preferences.tap()
        XCTAssertTrue(app.navigationBars["Notifications"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Messages privés"].exists)
        XCTAssertTrue(app.switches["Candidatures"].exists)
        XCTAssertTrue(app.switches["Confirmations de vente"].exists)
    }

    func testSavingThenRemovingListingSurvivesRelaunch() {
        let app = launch(["-kutanaMarket", "-kutanaDetail"])
        let bookmark = app.buttons["kutana-save-favorite"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 8))
        if bookmark.label == "Favori enregistré" { bookmark.tap() }
        XCTAssertEqual(bookmark.label, "Enregistrer en favori")
        bookmark.tap()
        XCTAssertEqual(bookmark.label, "Favori enregistré")
        app.terminate()
        app.launchArguments = ["-kutanaVisualQA", "-kutanaMarket", "-kutanaDetail"]
        app.launch()
        XCTAssertTrue(bookmark.waitForExistence(timeout: 8))
        XCTAssertEqual(bookmark.label, "Favori enregistré")
        bookmark.tap()
        XCTAssertEqual(bookmark.label, "Enregistrer en favori")
    }
}
