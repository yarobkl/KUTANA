#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI

/// Shared content for the unobtrusive first-login panel and the replayable guide.
struct KutanaWelcomeGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            step("Explorer les offres", "Dans Emploi, recherche un métier ou filtre les offres par contrat.", "briefcase")
            step("Acheter ou vendre", "Dans Annonces, explore les catégories. Touche + pour préparer un article ou, depuis Emploi, une offre. Connecte-toi avec Apple au moment de publier.", "tag")
            step("Garder tes favoris", "Touche le cœur d’une offre ou d’une annonce pour la retrouver dans Favoris.", "heart")
        }
        .padding(.vertical, 8)
    }

    private func step(_ title: String, _ detail: String, _ symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(KutanaTheme.accent)
                .frame(minWidth: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct KutanaFirstWelcome: View {
    let finish: () -> Void

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bienvenue sur KUTANA")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("kutana-welcome-title")
                Text("Découvre comment trouver une offre, acheter et vendre près de chez toi.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                KutanaWelcomeGuide()
            }
            Button("C’est parti", action: finish)
                .accessibilityIdentifier("kutana-welcome-finish")
            Button("Passer", action: finish)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("kutana-welcome-skip")
        }
    }
}
#endif
