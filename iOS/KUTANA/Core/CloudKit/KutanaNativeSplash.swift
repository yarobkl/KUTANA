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
    @State private var taglineOpacity = 0.0
    @State private var line: CGFloat = 0
    @State private var lineOpacity = 1.0
    @State private var loupeAngle = 0.0
    @State private var loupeOpacity = 0.0
    @State private var word: CGFloat = 0
    @State private var brandOpacity = 1.0
    @State private var lead: CGFloat = 0
    @State private var outline: CGFloat = 0
    @State private var inkOpacity = 1.0
    @State private var curtain = 1.0
    @State private var revealSearch = 0.0
    @State private var searchFrame: CGRect = .null

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let titleY = size.height * 0.635
            let sloganY = size.height * 0.69
            let captionSize = min(18, size.width * 0.039)
            let slogan = "Donnez une seconde vie à vos articles."
            let measured = (slogan as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: captionSize)]).width
            let lastLineWidth = min(size.width * 0.93, measured)
            let lineY = min(size.height * 0.75, sloganY + captionSize * 1.48)
            let start = CGPoint(x: size.width / 2 + lastLineWidth / 2, y: lineY)
            ZStack {
                // Cut only the transient overlay, never the underlying native view.
                ZStack {
                    photo(size)
                    brand(size: size, titleY: titleY, sloganY: sloganY, captionSize: captionSize, slogan: slogan)
                        .opacity(brandOpacity)
                    Path { path in
                        let left = size.width / 2 - lastLineWidth / 2
                        path.move(to: CGPoint(x: left, y: lineY))
                        path.addLine(to: CGPoint(x: left + lastLineWidth, y: lineY))
                    }
                    .trim(from: 0, to: line)
                    .stroke(KutanaTheme.champagne.opacity(0.34 * lineOpacity), style: StrokeStyle(lineWidth: 1.2))
                    if !searchFrame.isNull {
                        RoundedRectangle(cornerRadius: min(searchFrame.height / 2, 22), style: .continuous)
                            .frame(width: searchFrame.width + 2, height: searchFrame.height + 2)
                            .position(x: searchFrame.midX, y: searchFrame.midY)
                            .opacity(revealSearch)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
                .opacity(curtain)

                if !searchFrame.isNull {
                    let route = KutanaSearchStroke(start: start, field: searchFrame, isLead: true)
                    let edge = KutanaSearchStroke(start: start, field: searchFrame, isLead: false)
                    route.trim(from: max(0, lead - 0.17), to: lead)
                        .stroke(KutanaTheme.champagne, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .opacity(inkOpacity * Double(1 - min(1, outline * 5)))
                    edge.trim(from: 0, to: outline)
                        .stroke(KutanaTheme.warmGradient, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .opacity(inkOpacity)
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: min(17, searchFrame.height * 0.45), weight: .medium))
                        .rotationEffect(.degrees(loupeAngle))
                        .foregroundStyle(KutanaTheme.accent)
                        .frame(width: 26, height: 24)
                        .background(Color(uiColor: UIColor { traits in
                            traits.userInterfaceStyle == .dark
                                ? UIColor(white: 0.12, alpha: 1)
                                : UIColor(red: 0.89, green: 0.89, blue: 0.92, alpha: 1)
                        }), in: RoundedRectangle(cornerRadius: 7))
                        .position(x: searchFrame.minX + 19, y: searchFrame.midY)
                        .opacity(loupeOpacity)
                }

                KutanaSearchGeometry { frame in
                    if searchFrame != frame { searchFrame = frame }
                }
                .frame(width: size.width, height: size.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await animate() }
    }

    private func photo(_ size: CGSize) -> some View {
        ZStack {
            Color("KutanaLaunchBackground")
            Image("KutanaLaunchMarket")
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
            KutanaOpeningFilm()
                .frame(width: size.width, height: size.height)
                .clipped()

        }
    }

    @ViewBuilder private func brand(size: CGSize, titleY: CGFloat, sloganY: CGFloat, captionSize: CGFloat, slogan: String) -> some View {
        Image("KutanaYaroOpening")
            .resizable()
            .scaledToFit()
            .frame(width: min(103, size.width * 0.27), height: size.height * 0.082)
            .position(x: size.width / 2, y: size.height * 0.551)
        Text("KUTANA")
            .font(.system(size: min(33, size.width * 0.078), weight: .bold))
            .tracking(4)
            .foregroundStyle(Color(red: 1, green: 0.956, blue: 0.882))
            .fixedSize()
            .mask(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle().frame(width: proxy.size.width * word)
                }
            }
            .position(x: size.width / 2, y: titleY)

        VStack(spacing: max(1, captionSize * 0.15)) {
            Text("Explorez les offres d’emploi.")
            Text(slogan)
        }
        .font(.system(size: captionSize, weight: .regular))
        .foregroundStyle(Color(red: 0.984, green: 0.91, blue: 0.79))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(width: size.width * 0.94)
        .position(x: size.width / 2, y: sloganY)
        .opacity(taglineOpacity)
    }

    @MainActor private func animate() async {
        do {
            try await Task.sleep(for: .milliseconds(240))
            withAnimation(.easeInOut(duration: 0.82)) { word = 1 }
            try await Task.sleep(for: .milliseconds(150))
            withAnimation(.linear(duration: 2.10)) { line = 1 }
            try await Task.sleep(for: .milliseconds(650))
            withAnimation(.easeOut(duration: 0.25)) { taglineOpacity = 1 }
            // Keep the full two-line message and a measured reading window.
            try await Task.sleep(for: .milliseconds(1480))
            withAnimation(.easeInOut(duration: 0.5)) { lead = 1 }
            withAnimation(.easeOut(duration: 0.25)) { lineOpacity = 0 }
            try await Task.sleep(for: .milliseconds(125))
            withAnimation(.easeOut(duration: 0.37)) { brandOpacity = 0 }
            try await Task.sleep(for: .milliseconds(300))
            // Cover the stationary system glyph before the search window appears.
            loupeOpacity = 1
            withAnimation(.easeOut(duration: 0.25)) { revealSearch = 1 }
            withAnimation(.easeInOut(duration: 1.0)) {
                outline = 1
                loupeAngle = 360
            }
            withAnimation(.easeInOut(duration: 0.56).delay(0.10)) { curtain = 0 }
            try await Task.sleep(for: .milliseconds(680))
            unlock()
            try await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeOut(duration: 0.28)) {
                loupeOpacity = 0
                inkOpacity = 0
            }
            try await Task.sleep(for: .milliseconds(285))
            finish()
        } catch {
            // Overlay disappearance cancels the animation; no delayed callbacks mutate state.
        }
    }
}

private struct KutanaSearchStroke: Shape {
    var start: CGPoint
    var field: CGRect
    var isLead: Bool

    func path(in rect: CGRect) -> Path {
        let box = field.insetBy(dx: -0.5, dy: -0.5)
        let r = min(box.height / 2, 22)
        let left = CGPoint(x: box.minX + r, y: box.minY + r)
        let right = CGPoint(x: box.maxX - r, y: box.minY + r)
        let edge = CGPoint(x: box.maxX, y: right.y)
        var path = Path()
        if isLead {
            let gutter = min(rect.maxX - 5, box.maxX + 8)
            path.move(to: start)
            path.addCurve(to: edge,
                          control1: CGPoint(x: gutter, y: start.y - 8),
                          control2: CGPoint(x: gutter, y: edge.y + 24))
        } else {
            path.move(to: edge)
            path.addArc(center: right, radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            path.addLine(to: CGPoint(x: left.x, y: box.maxY))
            path.addArc(center: left, radius: r, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            path.addLine(to: CGPoint(x: right.x, y: box.minY))
            path.addArc(center: right, radius: r, startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
            path.closeSubpath()
        }
        return path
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

/// Read the visible UIKit search field's public geometry. Never use a guessed
/// position: if the field isn't visible there is a simple fade instead of a trace.
private struct KutanaSearchGeometry: UIViewRepresentable {
    let report: (CGRect) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.report = report
        return view
    }

    func updateUIView(_ view: Probe, context: Context) { view.report = report }

    final class Probe: UIView {
        var report: ((CGRect) -> Void)?
        private var task: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            task?.cancel()
            guard window != nil else { return }
            task = Task { @MainActor [weak self] in
                for _ in 0..<20 {
                    guard let self, !Task.isCancelled, let window = self.window else { return }
                    if !self.bounds.isEmpty, let frame = self.findSearch(in: window) {
                        self.report?(frame)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(75))
                }
            }
        }

        private func findSearch(in view: UIView) -> CGRect? {
            guard !view.isHidden, view.alpha > 0.01 else { return nil }
            if let bar = view as? UISearchBar, bar.window != nil {
                let field = bar.searchTextField
                let frame = field.convert(field.bounds, to: self)
                if frame.width >= 120, frame.height >= 25, frame.height <= 72,
                   frame.minY >= 0, frame.maxY < bounds.height * 0.48,
                   bounds.contains(frame) { return frame }
            }
            for child in view.subviews.reversed() {
                if let frame = findSearch(in: child) { return frame }
            }
            return nil
        }
    }
}
#endif
