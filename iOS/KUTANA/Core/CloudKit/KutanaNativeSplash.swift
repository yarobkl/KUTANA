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
            .allowsHitTesting(complete || reduceMotion)
            .accessibilityHidden(!complete && !reduceMotion)
            .overlay {
                if !complete && !reduceMotion {
                    LukaOpeningFilm(finish: { complete = true })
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

/// Plays the delivered clip once, without an extra title, animation or mix.
private struct LukaOpeningFilm: View {
    let finish: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color(red: 0.075, green: 0.055, blue: 0.047)
            LukaOpeningPlayer(finish: finish)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { finish() }
        }
        .task {
            // If AVPlayer cannot finish normally, do not trap the user on the intro.
            do {
                try await Task.sleep(for: .seconds(7))
                finish()
            } catch {}
        }
    }
}

private struct LukaOpeningPlayer: UIViewRepresentable {
    let finish: () -> Void

    func makeUIView(context: Context) -> FilmView {
        let view = FilmView()
        view.isUserInteractionEnabled = false
        do {
            // .ambient mixes with other apps without muting or ducking them.
            // Never activate or deactivate the audio session here.
            let session = AVAudioSession.sharedInstance()
            if session.category != .ambient {
                try session.setCategory(.ambient, mode: .default, options: [])
            }
        } catch {
            // A decorative clip must never risk interrupting the user's music.
            Task { @MainActor in finish() }
            return view
        }
        guard let url = Bundle.main.url(forResource: "LukaOpeningApproved", withExtension: "mp4") else {
            Task { @MainActor in finish() }
            return view
        }
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        // Preserve the supplied frame and tempo, with no crop or audio processing.
        view.video.videoGravity = .resizeAspect
        view.video.player = player
        for event in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
            let token = NotificationCenter.default.addObserver(forName: event, object: item, queue: .main) { _ in
                Task { @MainActor in finish() }
            }
            view.observers.append(token)
        }
        player.play()
        return view
    }

    func updateUIView(_ view: FilmView, context: Context) {}

    static func dismantleUIView(_ view: FilmView, coordinator: ()) {
        view.stop()
    }

    final class FilmView: UIView {
        var observers: [NSObjectProtocol] = []
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var video: AVPlayerLayer { layer as! AVPlayerLayer }

        func stop() {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers.removeAll()
            video.player?.pause()
            video.player = nil
        }
    }
}
#endif
