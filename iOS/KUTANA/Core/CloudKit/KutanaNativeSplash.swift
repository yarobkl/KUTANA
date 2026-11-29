#if KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit

/// A purely local, non-blocking launch presentation for the signed native app.
/// The catalogue starts loading underneath; this view never waits for CloudKit.
struct KutanaNativeLaunch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var completed = false

    var body: some View {
        KutanaCloudPreview()
            .overlay {
                if !completed {
                    KutanaNativeSplash {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                            completed = true
                        }
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
    }
}

private struct KutanaNativeSplash: View {
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var logoY: CGFloat = -520
    @State private var logoScale: CGFloat = 0.78
    @State private var wordProgress: CGFloat = 0
    @State private var subtitleOpacity = 0.0
    @State private var subtitleY: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let logoSide = min(112.0, max(88.0, geo.size.width * 0.28))
            ZStack {
                Color.white.ignoresSafeArea()

                NativeSplashWave()
                    .fill(LinearGradient(
                        colors: [KutanaTheme.blue, Color(red: 0.02, green: 0.25, blue: 0.85)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .frame(height: min(240, max(155, geo.size.height * 0.28)))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(edges: .bottom)
                    .accessibilityHidden(true)

                VStack(spacing: 19) {
                    Image("kutana_mark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: logoSide, height: logoSide)
                        .clipShape(RoundedRectangle(cornerRadius: logoSide * 0.23, style: .continuous))
                        .shadow(color: KutanaTheme.blue.opacity(0.20), radius: 15, x: 0, y: 9)
                        .offset(y: logoY)
                        .scaleEffect(logoScale)
                        .accessibilityHidden(true)

                    VStack(spacing: 8) {
                        Text("KUTANA")
                            .font(.system(size: 32, weight: .black))
                            .tracking(2)
                            .foregroundStyle(KutanaTheme.ink)
                            .fixedSize(horizontal: true, vertical: false)
                            .mask(alignment: .leading) {
                                GeometryReader { bounds in
                                    Rectangle().frame(width: bounds.size.width * wordProgress)
                                }
                            }
                        Text("Le marché des opportunités")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .opacity(subtitleOpacity)
                            .offset(y: subtitleY)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 18)
                .offset(y: -min(35, geo.size.height * 0.05))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("KUTANA. Le marché des opportunités.")
        .accessibilityIdentifier("kutana-native-splash")
        .task {
            if reduceMotion {
                logoY = 0
                logoScale = 1
                wordProgress = 1
                subtitleOpacity = 1
                subtitleY = 0
                try? await Task.sleep(for: .milliseconds(350))
            } else {
                withAnimation(.spring(response: 0.90, dampingFraction: 0.78)) {
                    logoY = 0
                    logoScale = 1
                }
                try? await Task.sleep(for: .milliseconds(950))
                guard !Task.isCancelled else { return }
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.55)
                withAnimation(.easeInOut(duration: 1.15)) { wordProgress = 1 }
                try? await Task.sleep(for: .milliseconds(1180))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.45)) {
                    subtitleOpacity = 1
                    subtitleY = 0
                }
                try? await Task.sleep(for: .milliseconds(1500))
            }
            guard !Task.isCancelled else { return }
            finish()
        }
    }
}

private struct NativeSplashWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.height))
        path.addCurve(to: CGPoint(x: rect.width, y: rect.height * 0.15),
                      control1: CGPoint(x: rect.width * 0.45, y: rect.height * 0.85),
                      control2: CGPoint(x: rect.width * 0.65, y: rect.height * 0.10))
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}
#endif
