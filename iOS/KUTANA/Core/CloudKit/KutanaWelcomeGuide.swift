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

/// A short native welcome, independent of any account or permission.
struct KutanaFirstWelcome: View {
    let finish: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Bienvenue sur KUTANA !")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("kutana-welcome-title")
                Text("Achète et vends près de chez toi, et découvre les offres d’emploi.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Label("Annonces : explore les articles ou dépose le tien.", systemImage: "tag")
                Label("Emploi : consulte les offres et postule.", systemImage: "briefcase")
                Label("Favoris : garde ce qui t’intéresse.", systemImage: "heart")
                Text("Tu peux explorer sans compte.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 540, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding()
            .padding(.top, 8)
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Passer", action: finish)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("kutana-welcome-skip")
                Spacer(minLength: 8)
                Button("C’est parti", action: finish)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("kutana-welcome-finish")
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .tint(KutanaTheme.accent)
    }
}
#endif
