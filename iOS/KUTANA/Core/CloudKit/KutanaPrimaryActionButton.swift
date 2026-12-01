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
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
        .tint(KutanaTheme.primaryActionTint)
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

/// A ring is indeterminate: it never looks complete until the server confirms.
struct KutanaApplicationSendIndicator: View {
    enum Phase: Equatable { case sending, savingCV, confirmed }
    let state: Phase

    init(state: Phase) { self.state = state }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false
    @State private var reveal = false

    var body: some View {
        let confirmed = state == .confirmed
        VStack(spacing: 7) {
            ZStack {
                Circle().strokeBorder(confirmed ? Color.green : Color.secondary.opacity(0.20),
                                      lineWidth: 3)
                if confirmed {
                    Image(systemName: "checkmark")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.green)
                        .scaleEffect(reveal || reduceMotion ? 1 : 0.72)
                } else {
                    Circle().trim(from: 0, to: 0.72)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(spin ? 270 : -90))
                }
            }
            .frame(width: 39, height: 39)
            if !confirmed { Text(state == .savingCV ? "Enregistrement privé du CV…" : "Envoi en cours…").font(.footnote).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(confirmed ? "Envoi confirmé" : (state == .savingCV ? "Enregistrement privé du CV" : "Envoi en cours"))
        .accessibilityIdentifier(confirmed ? "kutana-application-send-confirmed" : "kutana-application-send-progress")
        .onAppear {
            if confirmed {
                withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.67)) { reveal = true }
            } else if !reduceMotion {
                withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) { spin = true }
            }
        }
    }
}
