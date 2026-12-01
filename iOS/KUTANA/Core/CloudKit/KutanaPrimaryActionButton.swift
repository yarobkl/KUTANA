import SwiftUI

struct KutanaPrimaryActionButton: View {
    private let title: LocalizedStringKey
    private let symbol: String
    private let action: () -> Void

    init(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
    }
}

struct KutanaJobApplyButton: View {
    let allowsQuick: Bool
    let onCV: () -> Void
    let onQuick: () -> Void
    @State private var choices = false

    var body: some View {
        KutanaPrimaryActionButton("Postuler", symbol: "doc.badge.plus") {
            if allowsQuick { choices = true } else { onCV() }
        }
        .accessibilityIdentifier("kutana-open-application")
        .confirmationDialog("Comment veux-tu postuler ?", isPresented: $choices, titleVisibility: .visible) {
            Button("Candidature rapide", action: onQuick)
            Button("Avec un CV", action: onCV)
            Button("Annuler", role: .cancel) {}
        }
    }
}
