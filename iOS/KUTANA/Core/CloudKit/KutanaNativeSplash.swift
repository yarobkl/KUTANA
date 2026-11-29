#if KUTANA_NATIVE_CANDIDATE
import SwiftUI

/// Starts the catalogue immediately and reveals that same live view as a rising card.
/// The handoff is local and never waits for a network response or sign-in.
struct KutanaNativeLaunch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var titleVisible = false
    @State private var lift: CGFloat = 0
    @State private var complete = false

    var body: some View {
        GeometryReader { proxy in
            let fullHeight = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            let remaining = 1 - lift
            ZStack {
                if !complete {
                    KutanaMidnightSplash(titleVisible: titleVisible || reduceMotion)
                        .accessibilityHidden(true)
                }
                KutanaCloudPreview()
                    .clipShape(RoundedRectangle(cornerRadius: remaining * 32, style: .continuous))
                    .scaleEffect(1 - remaining * 0.055, anchor: .bottom)
                    .offset(y: reduceMotion ? 0 : remaining * fullHeight)
                    .opacity(reduceMotion && !complete ? 0 : 1)
                    .allowsHitTesting(complete)
                    .accessibilityHidden(!complete)
            }
            .background {
                if !complete {
                    Color(red: 0.025, green: 0.045, blue: 0.11).ignoresSafeArea()
                }
            }
        }
        .task(id: reduceMotion) { await playOpening() }
    }

    @MainActor
    private func playOpening() async {
        guard !complete else { return }
        do {
            if reduceMotion {
                try await Task.sleep(for: .milliseconds(180))
                lift = 1
                complete = true
                return
            }

            withAnimation(.easeOut(duration: 0.34)) { titleVisible = true }
            try await Task.sleep(for: .milliseconds(620))
            withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.72)) { lift = 1 }
            try await Task.sleep(for: .milliseconds(740))
            complete = true
        } catch {
            // A motion-setting change restarts the presentation using the new setting.
        }
    }
}

private struct KutanaMidnightSplash: View {
    let titleVisible: Bool

    var body: some View {
        ZStack {
            Color(red: 0.025, green: 0.045, blue: 0.11)
            RadialGradient(
                colors: [KutanaTheme.blue.opacity(0.33), .clear],
                center: .init(x: 0.5, y: 0.43), startRadius: 0, endRadius: 240
            )
            VStack(spacing: 16) {
                Image("kutana_mark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 90, height: 90)
                    .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                    .shadow(color: KutanaTheme.blue.opacity(0.44), radius: 24, x: 0, y: 7)
                Text("KUTANA")
                    .font(.system(size: 29, weight: .bold))
                    .tracking(4)
                    .foregroundStyle(.white)
            }
            .scaleEffect(titleVisible ? 1 : 0.93)
            .offset(y: titleVisible ? -18 : -6)
            .opacity(titleVisible ? 1 : 0)
        }
        .ignoresSafeArea()
        .accessibilityIdentifier("kutana-native-splash")
    }
}
#endif
