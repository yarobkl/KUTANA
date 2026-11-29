#if DEBUG || KUTANA_NATIVE_CANDIDATE
import SwiftUI

/// The K motif is drawn once as native vectors, so it stays crisp on each
/// display and does not require a remote image to load the home screen.
struct KutanaCatalogueHero: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    let symbol: String
    var compact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var ornamentPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 11) {
            Label(eyebrow, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .tracking(1)
                .foregroundStyle(KutanaTheme.champagne)
            Text(title)
                .font((compact ? Font.title2 : .largeTitle).weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.88))
        }
        .foregroundStyle(.white)
        .padding(compact ? 20 : 23)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .trailing) {
                LinearGradient(colors: [KutanaTheme.ink,
                                        KutanaTheme.copperDeep],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if !typeSize.isAccessibilitySize {
                    GeometryReader { geometry in
                        let x = geometry.size.width
                        let y = geometry.size.height
                        Path { p in
                            p.move(to: CGPoint(x: x * 0.79, y: -y * 0.1))
                            p.addLine(to: CGPoint(x: x * 1.12, y: -y * 0.1))
                            p.addLine(to: CGPoint(x: x * 0.92, y: y * 0.52))
                            p.addLine(to: CGPoint(x: x * 1.13, y: y * 1.1))
                            p.addLine(to: CGPoint(x: x * 0.78, y: y * 1.1))
                            p.addLine(to: CGPoint(x: x * 0.64, y: y * 0.52))
                            p.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [KutanaTheme.copperLight.opacity(0.32), KutanaTheme.champagne.opacity(0.05)],
                                             startPoint: .trailing, endPoint: .leading))
                    }
                    .opacity(ornamentPresented ? 1 : 0.55)
                    .offset(x: ornamentPresented ? 0 : 8)
                    .accessibilityHidden(true)
                }
            }
            .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: compact ? 20 : 26))
        .onAppear {
            if reduceMotion { ornamentPresented = true }
            else { withAnimation(.easeOut(duration: 0.38)) { ornamentPresented = true } }
        }
    }
}
#endif
