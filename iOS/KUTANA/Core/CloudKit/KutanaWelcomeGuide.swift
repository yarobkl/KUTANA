#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI

/// Full guide available anytime from the account tab.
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
#endif
