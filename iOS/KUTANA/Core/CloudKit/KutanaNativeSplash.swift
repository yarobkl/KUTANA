#if KUTANA_NATIVE_CANDIDATE
import SwiftUI

/// The live catalogue stays mounted and starts loading under the opening.
struct KutanaNativeLaunch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var wordProgress: CGFloat = 0
    @State private var lift: CGFloat = 0
    @State private var complete = false

    var body: some View {
        // Keep the TabView as the root-sized view and do not clip its safe-area
        // extensions; the system glass tab bar must clear the home indicator.
        let remaining = 1 - lift
        KutanaCloudPreview()
            .visualEffect { content, proxy in
                content
                    .scaleEffect(1 - remaining * 0.045, anchor: .bottom)
                    .offset(y: reduceMotion ? 0 : remaining * (proxy.size.height + 80))
            }
            .opacity(reduceMotion && !complete ? 0 : 1)
            .allowsHitTesting(complete)
            .accessibilityHidden(!complete)
            .background {
                if !complete {
                    KutanaMidnightSplash(wordProgress: reduceMotion ? 1 : wordProgress)
                        .accessibilityHidden(true)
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

            try await Task.sleep(for: .milliseconds(180))
            withAnimation(.easeInOut(duration: 0.78)) { wordProgress = 1 }
            // Leave the fully written name on screen before the handoff.
            try await Task.sleep(for: .milliseconds(1500))
            withAnimation(.timingCurve(0.28, 0, 0.22, 1, duration: 1.03)) { lift = 1 }
            try await Task.sleep(for: .milliseconds(1050))
            complete = true
        } catch {
            // A motion-setting change restarts the presentation with the new setting.
        }
    }
}

private struct KutanaMidnightSplash: View {
    let wordProgress: CGFloat

    var body: some View {
        ZStack {
            Color(red: 0.025, green: 0.045, blue: 0.11)
            RadialGradient(
                colors: [KutanaTheme.blue.opacity(0.33), .clear],
                center: .init(x: 0.5, y: 0.43), startRadius: 0, endRadius: 240
            )
            VStack(spacing: 20) {
                Image("kutana_mark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 94, height: 94)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: KutanaTheme.blue.opacity(0.44), radius: 24, x: 0, y: 7)

                Text("KUTANA")
                    .font(.system(size: 36, weight: .bold))
                    .tracking(4)
                    .foregroundStyle(.white)
                    .fixedSize()
                    .mask(alignment: .leading) {
                        GeometryReader { proxy in
                            Rectangle().frame(width: proxy.size.width * wordProgress)
                        }
                    }
            }
            .offset(y: -18)
        }
        .ignoresSafeArea()
        .accessibilityIdentifier("kutana-native-splash")
    }
}
#endif
