import XCTest

final class FixtureUITests: XCTestCase {
    @MainActor func testPrivateSaleRoundTripOptInAndReopen() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let client = FixtureClient(port: FixtureConfiguration.port)
        app.launch()
        tap("Vendeur fictif", in: app)
        waitText("Aucune conversation.", in: app)
        XCTAssertFalse(app.buttons["Rechercher une notification fictive"].exists)
        tap("Activer les notifications fictives", in: app)
        tap("Rechercher une notification fictive", in: app)
        XCTAssertTrue(app.staticTexts["fixture.note"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["fixture.note"].label, "Aucune notification fictive.")

        // Second authenticated synthetic client, using the same real loopback transport.
        let buyer = try await client.login("buyer")
        let sale = try await client.open(kind: "sale", context: FixtureConfiguration.sale, session: buyer)
        let first = try await client.send(sale.id, operation: UUID(), choice: .availability, session: buyer)
        tap("Rechercher une notification fictive", in: app)
        tap("fixture.alert", in: app)
        waitText("Annonce disponible", in: app)
        waitText(FixtureClient.Choice.availability.text, in: app)
        tap("fixture.draft.shortcut", in: app)
        XCTAssertTrue(app.staticTexts["fixture.draft"].waitForExistence(timeout: 5))
        tap("fixture.send.prepare", in: app)
        tap("fixture.send.cancel", in: app)
        let verifier = try await client.login("buyer")
        let cancelled = try await client.thread(sale.id, session: verifier)
        XCTAssertEqual(cancelled.timeline.map(\.id), [first.id])
        tap("fixture.send.prepare", in: app)
        tap("fixture.send.confirm", in: app)
        XCTAssertTrue(app.staticTexts["fixture.note"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["fixture.note"].label, "Message enregistré par le courtier de recette.")
        let answered = try await client.thread(sale.id, session: verifier)
        XCTAssertEqual(answered.timeline.map(\.opaque_packet), [FixtureClient.Choice.availability.wire, FixtureClient.Choice.available.wire])
        tap("Boîte de réception", in: app)
        tap("Désactiver les notifications fictives", in: app)
        XCTAssertFalse(app.buttons["Rechercher une notification fictive"].exists)
        _ = try await client.send(sale.id, operation: UUID(), choice: .availability, session: verifier)
        tap("Activer les notifications fictives", in: app)
        tap("Rechercher une notification fictive", in: app)
        XCTAssertTrue(app.staticTexts["fixture.note"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["fixture.note"].label, "Aucune notification fictive.")
        app.terminate()
        app.launch()
        tap("Tiers fictif", in: app)
        waitText("Aucune conversation.", in: app)
        tap("Changer d’identité de recette", in: app)
        tap("Acheteur fictif", in: app)
        tap("Annonce de recette", in: app)
        waitText(FixtureClient.Choice.available.text, in: app)
        tap("Boîte de réception", in: app)
        tap("Ouvrir ma candidature fictive", in: app)
        waitText("Candidature reçue", in: app)
        XCTAssertFalse(app.staticTexts["CV consulté"].exists)
        XCTAssertFalse(app.staticTexts["Le recruteur est intéressé"].exists)
    }

    @MainActor private func tap(_ title: String, in app: XCUIApplication) {
        let button = app.buttons[title].firstMatch
        for _ in 0..<4 {
            if button.exists && button.isHittable && button.isEnabled { button.tap(); return }
            if !button.exists { _ = button.waitForExistence(timeout: 2) }
            if button.exists && button.isHittable && button.isEnabled { button.tap(); return }
            if !button.isHittable { app.swipeUp() }
        }
        XCTAssertTrue(button.exists && button.isHittable && button.isEnabled, title)
    }
    @MainActor private func waitText(_ content: String, in app: XCUIApplication) {
        let label = app.staticTexts[content].firstMatch
        if !label.waitForExistence(timeout: 4) {
            app.swipeUp()
            XCTAssertTrue(label.waitForExistence(timeout: 5), content)
        }
    }
}
