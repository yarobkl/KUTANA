#if KUTANA_NATIVE_CANDIDATE
import SwiftUI

struct KutanaCatalogueHeader<Actions: View>: View {
    let title: String
    let prompt: String
    let identifier: String
    @Binding var query: String
    @ViewBuilder var actions: () -> Actions
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("kutana-\(identifier)-title")
                Spacer(minLength: 0)
                actions().layoutPriority(1)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(prompt, text: $query)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searching)
                    .onSubmit { searching = false }
                    .accessibilityIdentifier("kutana-\(identifier)-search")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 32, minHeight: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Effacer la recherche")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(.secondary.opacity(0.13), in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 5)
        .padding(.bottom, 8)
        .background(.background)
    }
}
#endif
