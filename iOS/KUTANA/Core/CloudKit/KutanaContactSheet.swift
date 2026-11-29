#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI

/// Simulated user flow. It never submits a real message, starts a share or
/// resolves a real person's identity.
struct KutanaContactSheet: View {
    let target: KutanaContactPolicy.Target
    @Environment(\.dismiss) private var dismiss
    @State private var message: String
    @State private var showPreview = false

    init(target: KutanaContactPolicy.Target) {
        self.target = target
        _message = State(initialValue: target.defaultText)
    }

    private var title: String {
        switch target {
        case .listing: "Contacter le vendeur"
        case .followUp: "Relancer ma candidature"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Message privé") {
                    if showPreview {
                        Text(message.trimmingCharacters(in: .whitespacesAndNewlines))
                            .accessibilityIdentifier("kutana-contact-reviewed-text")
                    } else {
                        TextField("Ton message", text: $message, axis: .vertical)
                            .lineLimit(4...8)
                            .accessibilityIdentifier("kutana-contact-message")
                    }
                }
                if !showPreview, case .followUp = target {
                    KutanaWritingAssistBox(mode: .followUp, input: message) { _, proposedText in message = proposedText }
                }
                Section {
                    if showPreview {
                        Text("Aperçu de développement. Aucun message n’a été envoyé.")
                            .accessibilityIdentifier("kutana-contact-not-sent")
                        Button("Modifier") { showPreview = false }
                    } else {
                        Button("Vérifier le message") { showPreview = true }
                            .disabled((try? KutanaPrivateMessage.Draft(text: message)) == nil)
                            .accessibilityIdentifier("kutana-contact-review")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        }
    }
}
#endif
