#if KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit
import AVFoundation
import UserNotifications

/// The catalogue remains mounted and keeps its own layout and system tab bar.
struct KutanaNativeLaunch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var complete = false
    @State private var interactive = false
    @State private var showFirstWelcome = false
    @State private var welcomeReady = false
    @State private var askingForNotifications = false

    private var welcomeStorageKey: String? {
        #if targetEnvironment(simulator)
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-kutanaVisualQA") {
            guard let token = process.environment["KUTANA_WELCOME_UI_TEST"],
                  let run = UUID(uuidString: token) else { return nil }
            return "kutana.firstLaunchWelcome.fixture." + run.uuidString
        }
        #endif
        return "kutana.firstLaunchWelcome.v1"
    }

    var body: some View {
        KutanaCloudPreview()
            .allowsHitTesting(interactive || complete || reduceMotion)
            .accessibilityHidden(!interactive && !complete && !reduceMotion)
            .overlay {
                if !complete && !reduceMotion {
                    KutanaMarketOpening(unlock: { interactive = true }, finish: { complete = true })
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: reduceMotion, initial: true) { _, reduced in
                if reduced { complete = true }
            }
            .onChange(of: complete, initial: true) { _, finished in
                guard finished, let key = welcomeStorageKey else { return }
                if UserDefaults.standard.bool(forKey: key) { welcomeReady = true }
                else { showFirstWelcome = true }
            }
            .task(id: welcomeReady && scenePhase == .active) {
                guard welcomeReady, scenePhase == .active else { return }
                await requestNotificationsIfNeeded()
            }
            .sheet(isPresented: $showFirstWelcome, onDismiss: {
                markWelcomeSeen()
                welcomeReady = true
            }) {
                KutanaFirstWelcome {
                    markWelcomeSeen()
                    showFirstWelcome = false
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
    }

    @MainActor private func requestNotificationsIfNeeded() async {
        #if !targetEnvironment(simulator)
        guard Bundle.main.object(forInfoDictionaryKey: "KutanaNativeAlertsEnabled") as? Bool == true,
              !askingForNotifications else { return }
        let key = "kutana.didAskForNotificationPermission.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        askingForNotifications = true
        defer { askingForNotifications = false }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard !Task.isCancelled, scenePhase == .active else { return }
        if settings.authorizationStatus == .notDetermined {
            do {
                _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch { return }
        }
        UserDefaults.standard.set(true, forKey: key)
        #endif
    }

    private func markWelcomeSeen() {
        guard let key = welcomeStorageKey else { return }
        UserDefaults.standard.set(true, forKey: key)
    }
}

private struct KutanaMarketOpening: View {
    let unlock: () -> Void
    let finish: () -> Void
    @State private var logoLanded = false
    @State private var letteringVisible = false
    @State private var captionVisible = false
    @State private var isLeaving = false
    private let letters = Array("LUKA")

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                Color("KutanaLaunchBackground")
                Image("KutanaLaunchMarket")
                    .resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                KutanaOpeningFilm()
                    .frame(width: size.width, height: size.height)
                    .clipped()
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.58), Color.black.opacity(0.72)],
                    startPoint: .top, endPoint: .bottom
                )
                signature(size)
                    .position(x: size.width / 2, y: size.height * 0.62)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .opacity(isLeaving ? 0 : 1)
        }
        .task { await animate() }
    }

    private func signature(_ size: CGSize) -> some View {
        VStack(spacing: 0) {
            Image("KutanaYaroOpening")
                .resizable()
                .scaledToFit()
                .frame(width: min(105, size.width * 0.27), height: min(70, size.height * 0.09))
                .opacity(logoLanded ? 1 : 0)
                .offset(y: logoLanded ? 0 : -min(92, size.height * 0.12))
                .scaleEffect(logoLanded ? 1 : 0.88)
                .rotationEffect(.degrees(logoLanded ? 0 : -7))

            HStack(spacing: 6) {
                ForEach(letters.indices, id: \.self) { index in
                    Text(String(letters[index]))
                        .font(.system(size: min(49, size.width * 0.121), weight: .heavy))
                        .opacity(letteringVisible ? 1 : 0)
                        .offset(y: letteringVisible ? 0 : 12)
                        .scaleEffect(letteringVisible ? 1 : 0.94)
                        .animation(.spring(response: 0.36, dampingFraction: 0.8)
                            .delay(Double(index) * 0.047), value: letteringVisible)
                }
            }
            .foregroundStyle(Color(red: 1, green: 0.956, blue: 0.882))
            .accessibilityLabel("LUKA")
            .padding(.top, 10)

            Text("Tout ce que tu cherches, au même endroit.")
                .font(.system(size: min(16, size.width * 0.044), weight: .medium))
                .foregroundStyle(Color(red: 0.984, green: 0.91, blue: 0.79))
                .multilineTextAlignment(.center)
                .frame(maxWidth: min(340, size.width * 0.86))
                .padding(.top, 9)
                .opacity(captionVisible ? 1 : 0)
                .offset(y: captionVisible ? 0 : 8)

            Capsule()
                .fill(KutanaTheme.champagne.opacity(0.8))
                .frame(width: 40, height: 1.5)
                .scaleEffect(x: captionVisible ? 1 : 0.01)
                .opacity(captionVisible ? 1 : 0)
                .padding(.top, 14)
        }
    }

    @MainActor private func animate() async {
        do {
            // The catalogue is already mounted. All beats overlap and no network call holds the intro.
            try await Task.sleep(for: .milliseconds(50))
            withAnimation(.spring(response: 0.46, dampingFraction: 0.61)) { logoLanded = true }
            try await Task.sleep(for: .milliseconds(200))
            letteringVisible = true
            try await Task.sleep(for: .milliseconds(225))
            withAnimation(.easeOut(duration: 0.29)) { captionVisible = true }
            try await Task.sleep(for: .milliseconds(720))
            withAnimation(.easeInOut(duration: 0.32)) { isLeaving = true }
            try await Task.sleep(for: .milliseconds(260))
            unlock()
            try await Task.sleep(for: .milliseconds(75))
            finish()
        } catch {
            // Reduce Motion bypasses or dismisses the overlay. A cancelled view must not call back.
        }
    }
}

/// Short, bundled, silent motion plate. The still poster below is visible before
/// the first decoded frame, on missing media, and if playback cannot start.
private struct KutanaOpeningFilm: UIViewRepresentable {
    func makeUIView(context: Context) -> FilmView {
        let view = FilmView()
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        guard let url = Bundle.main.url(forResource: "KutanaOpeningMarket", withExtension: "mp4") else { return view }
        // A muted player doesn't change the default audio session's mixing
        // policy. Ambient allows music and podcasts from other apps to continue
        // at their original volume. Never explicitly activate, deactivate, or
        // restore a nonmixing category for a decorative opening.
        do {
            let session = AVAudioSession.sharedInstance()
            if session.category != .ambient {
                try session.setCategory(.ambient, mode: .default, options: [])
            }
        } catch {
            // The poster and SwiftUI opening still animate without the film.
            return view
        }
        let player = AVPlayer(url: url)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        view.video.player = player
        view.video.videoGravity = .resizeAspectFill
        player.play()
        return view
    }

    func updateUIView(_ view: FilmView, context: Context) {}

    static func dismantleUIView(_ view: FilmView, coordinator: ()) {
        view.video.player?.pause()
        view.video.player = nil
    }

    final class FilmView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var video: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

#endif
