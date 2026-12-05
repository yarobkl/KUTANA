#if KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UserNotifications

/// Keep the catalogue mounted from frame one. Only the first-time welcome is interactive.
struct KutanaNativeLaunch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var needsWelcome = KutanaNativeLaunch.shouldShowWelcome()
    @State private var openingFinished = false
    @State private var askingForNotifications = false

    private static var welcomeStorageKey: String? {
        #if targetEnvironment(simulator)
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-kutanaVisualQA") {
            guard let token = process.environment["KUTANA_WELCOME_UI_TEST"],
                  let run = UUID(uuidString: token) else { return nil }
            return "kutana.firstLaunchWelcome.fixture." + run.uuidString
        }
        #endif
        // Preserve the receipt from previous releases: returning users do not see a new welcome.
        return "kutana.firstLaunchWelcome.v1"
    }

    private static func shouldShowWelcome() -> Bool {
        guard let key = welcomeStorageKey else { return false }
        return !UserDefaults.standard.bool(forKey: key)
    }

    var body: some View {
        KutanaCloudPreview()
            .allowsHitTesting(!needsWelcome)
            .accessibilityHidden(needsWelcome)
            .overlay {
                if needsWelcome {
                    KutanaCopperOpening(reduceMotion: reduceMotion, welcomeAction: dismissWelcome, finish: {})
                        .transition(.opacity)
                } else if !openingFinished && !reduceMotion {
                    KutanaCopperOpening(reduceMotion: false, welcomeAction: nil) {
                        openingFinished = true
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: reduceMotion, initial: true) { _, isReduced in
                if isReduced { openingFinished = true }
            }
            .task(id: openingFinished && !needsWelcome && scenePhase == .active) {
                guard openingFinished, !needsWelcome, scenePhase == .active else { return }
                await requestNotificationsIfNeeded()
            }
    }

    @MainActor private func dismissWelcome() {
        guard needsWelcome else { return }
        if let key = Self.welcomeStorageKey {
            UserDefaults.standard.set(true, forKey: key)
        }
        openingFinished = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            needsWelcome = false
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
}

private struct KutanaCopperOpening: View {
    let reduceMotion: Bool
    let welcomeAction: (() -> Void)?
    let finish: () -> Void
    @State private var reveal: CGFloat = 0
    @State private var exit: CGFloat = 1
    @State private var brandVisible = false
    @State private var writingProgress: CGFloat = 0
    @State private var welcomeCaptionVisible = false
    @ScaledMetric(relativeTo: .largeTitle) private var inkHeight: CGFloat = 48

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                copperPlate(size)
                    .ignoresSafeArea()

                if let welcomeAction {
                    LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.26)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                    firstWelcome(welcomeAction)
                } else {
                    signature(size)
                        .position(x: size.width / 2, y: size.height * 0.58)
                        .opacity(brandVisible ? 1 : 0)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .mask {
            if welcomeAction == nil {
                KutanaCopperFront(progress: exit, closesToTop: true)
                    .ignoresSafeArea()
            } else {
                Rectangle().ignoresSafeArea()
            }
        }
        .task(id: reduceMotion) { await animate() }
    }

    private func copperPlate(_ size: CGSize) -> some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.40, green: 0.20, blue: 0.15), Color("KutanaLaunchBackground")],
                startPoint: .topTrailing, endPoint: .bottomLeading
            )
            GeometryReader { proxy in
                Image("KutanaLaunchMarket")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .overlay {
                        LinearGradient(
                            colors: [.black.opacity(0.10), .black.opacity(0.48), .black.opacity(0.88)],
                            startPoint: .top, endPoint: .bottom
                        )
                    }
                    .mask { KutanaCopperFront(progress: reduceMotion ? 1 : reveal, closesToTop: true) }
            }
            if !reduceMotion {
                KutanaCopperFront(progress: reveal, closesToTop: false)
                    .stroke(KutanaTheme.champagne.opacity(0.88), lineWidth: 1.25)
                    .shadow(color: KutanaTheme.champagne.opacity(0.42), radius: 5)
            }
        }
        .frame(minWidth: size.width, minHeight: size.height)
        .accessibilityHidden(true)
    }

    private func signature(_ size: CGSize) -> some View {
        VStack(spacing: 10) {
            brandMark(width: min(105, size.width * 0.27))
            Text("LUKA")
                .font(.system(size: min(49, size.width * 0.121), weight: .heavy))
                .tracking(6)
            Text("Tout ce que tu cherches, au même endroit.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
        .foregroundStyle(Color(red: 1, green: 0.96, blue: 0.89))
    }

    private func firstWelcome(_ action: @escaping () -> Void) -> some View {
        ViewThatFits(in: .vertical) {
            welcomeLayout(action)
            ScrollView { welcomeLayout(action) }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
    }

    private func welcomeLayout(_ action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            brandMark(width: 84)
                .padding(.bottom, 6)
            welcomeLettering
            Text("Bienvenue sur LUKA")
                .font(.title2.weight(.semibold))
                .opacity(reduceMotion || welcomeCaptionVisible ? 1 : 0)
                .accessibilityHidden(!reduceMotion && !welcomeCaptionVisible)
                .accessibilityIdentifier("kutana-welcome-title")
            Text("Tu peux explorer sans compte.")
                .font(.subheadline)
                .padding(.top, 5)
            Button("C’est parti", action: action)
                .buttonStyle(.borderedProminent)
                .tint(KutanaTheme.champagne)
                .foregroundStyle(.black)
                .controlSize(.large)
                .padding(.top, 12)
                .accessibilityIdentifier("kutana-welcome-finish")
            Button("Passer", action: action)
                .buttonStyle(.plain)
                .padding(.vertical, 8)
                .accessibilityIdentifier("kutana-welcome-skip")
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(Color(red: 1, green: 0.96, blue: 0.89))
        .frame(maxWidth: .infinity)
    }

    private var welcomeLettering: some View {
        let written = reduceMotion ? 1 : writingProgress
        return VStack(spacing: 5) {
            letteringLine("MBOTE", progress: min(1, written / 0.37), height: inkHeight)
            letteringLine("BOYE MALAMU", progress: max(0, (written - 0.37) / 0.63), height: inkHeight)
        }
        .accessibilityHidden(true)
        .overlay {
            // VoiceOver reads the exact greeting as text, not as individual strokes.
            Text("MBOTE BOYE MALAMU")
                .font(.headline)
                .foregroundStyle(.clear)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("kutana-welcome-lingala")
                .allowsHitTesting(false)
        }
    }

    private func letteringLine(_ line: String, progress: CGFloat, height: CGFloat) -> some View {
        KutanaWelcomeInk(line: line)
            .trim(from: 0, to: progress)
            .stroke(
                LinearGradient(colors: [Color(red: 1, green: 0.98, blue: 0.91), KutanaTheme.champagne],
                               startPoint: .top, endPoint: .bottom),
                style: StrokeStyle(lineWidth: min(3.2, height * 0.066), lineCap: .round, lineJoin: .round)
            )
            .frame(height: height)
    }

    private func brandMark(width: CGFloat) -> some View {
        Image("KutanaYaroOpening")
            .resizable()
            .scaledToFit()
            .frame(width: width, height: width * 0.65)
            .accessibilityHidden(true)
    }

    @MainActor private func animate() async {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.68)) { reveal = 1 }
        if welcomeAction != nil {
            withAnimation(.easeInOut(duration: 1.45)) { writingProgress = 1 }
            do {
                try await Task.sleep(for: .milliseconds(1040))
                withAnimation(.easeOut(duration: 0.3)) { welcomeCaptionVisible = true }
            } catch {}
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(210))
            withAnimation(.easeOut(duration: 0.25)) { brandVisible = true }
            try await Task.sleep(for: .milliseconds(620))
            // A second sweep uncovers the already-mounted, live native catalogue.
            withAnimation(.easeInOut(duration: 0.32)) { exit = 0 }
            try await Task.sleep(for: .milliseconds(320))
            finish()
        } catch {
            // A dismissed or superseded overlay must not commit a completion.
        }
    }
}

/// Original pen paths in writing order, revealed by path length instead of a text fade.
private struct KutanaWelcomeInk: Shape {
    let line: String

    func path(in rect: CGRect) -> Path {
        let columns = line.reduce(CGFloat.zero) { $0 + ($1 == " " ? 0.43 : 1) }
        guard columns > 0 else { return Path() }
        let glyphWidth = min(rect.width / columns, rect.height * 0.88)
        let glyphHeight = min(rect.height, glyphWidth * 1.42)
        var x = (rect.width - glyphWidth * columns) / 2
        let y = (rect.height - glyphHeight) / 2
        var path = Path()
        for letter in line {
            if letter == " " {
                x += glyphWidth * 0.43
                continue
            }
            path.addPath(strokes(for: letter), transform: CGAffineTransform(
                a: glyphWidth, b: 0, c: 0, d: glyphHeight, tx: x, ty: y
            ))
            x += glyphWidth
        }
        return path
    }

    private func strokes(for letter: Character) -> Path {
        var path = Path()
        func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
        func curve(_ x: CGFloat, _ y: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        }
        switch letter {
        case "M":
            move(0.06, 0.88)
            curve(0.34, 0.16, 0.20, 0.86, 0.26, 0.25)
            curve(0.46, 0.79, 0.41, 0.07, 0.38, 0.63)
            curve(0.79, 0.16, 0.56, 0.62, 0.73, 0.11)
            curve(0.86, 0.84, 0.86, 0.18, 0.73, 0.82)
            curve(0.95, 0.79, 0.89, 0.87, 0.94, 0.81)
        case "B":
            move(0.17, 0.84)
            curve(0.36, 0.18, 0.28, 0.67, 0.27, 0.35)
            move(0.14, 0.25)
            curve(0.70, 0.31, 0.29, 0.10, 0.76, 0.10)
            curve(0.39, 0.49, 0.67, 0.42, 0.50, 0.49)
            curve(0.85, 0.60, 0.59, 0.47, 0.84, 0.45)
            curve(0.13, 0.83, 0.85, 0.80, 0.35, 0.94)
        case "O":
            move(0.72, 0.21)
            curve(0.13, 0.68, 0.50, 0.04, 0.12, 0.28)
            curve(0.76, 0.72, 0.14, 1.01, 0.59, 0.90)
            curve(0.64, 0.19, 1.02, 0.49, 0.91, 0.21)
            curve(0.38, 0.26, 0.53, 0.17, 0.44, 0.20)
        case "T":
            move(0.11, 0.22)
            curve(0.89, 0.16, 0.30, 0.15, 0.65, 0.24)
            move(0.56, 0.22)
            curve(0.31, 0.85, 0.48, 0.36, 0.46, 0.72)
        case "E":
            move(0.83, 0.21)
            curve(0.31, 0.21, 0.70, 0.10, 0.47, 0.14)
            curve(0.23, 0.82, 0.28, 0.37, 0.03, 0.81)
            curve(0.75, 0.77, 0.37, 0.85, 0.58, 0.83)
            move(0.25, 0.50)
            curve(0.65, 0.45, 0.35, 0.46, 0.54, 0.52)
        case "Y":
            move(0.16, 0.18)
            curve(0.48, 0.57, 0.24, 0.32, 0.26, 0.52)
            curve(0.85, 0.16, 0.66, 0.61, 0.79, 0.29)
            move(0.68, 0.42)
            curve(0.28, 0.88, 0.62, 0.64, 0.48, 0.81)
        case "A":
            move(0.06, 0.88)
            curve(0.61, 0.16, 0.22, 0.78, 0.43, 0.29)
            curve(0.84, 0.81, 0.72, 0.08, 0.75, 0.71)
            move(0.25, 0.63)
            curve(0.76, 0.59, 0.41, 0.57, 0.61, 0.63)
        case "L":
            move(0.46, 0.16)
            curve(0.27, 0.63, 0.46, 0.33, 0.32, 0.49)
            curve(0.34, 0.83, 0.24, 0.71, 0.20, 0.85)
            curve(0.85, 0.71, 0.51, 0.82, 0.74, 0.80)
        case "U":
            move(0.26, 0.17)
            curve(0.21, 0.74, 0.24, 0.36, 0.04, 0.66)
            curve(0.72, 0.54, 0.37, 0.96, 0.63, 0.71)
            curve(0.81, 0.17, 0.79, 0.42, 0.80, 0.27)
            curve(0.85, 0.83, 0.80, 0.39, 0.66, 0.82)
        default:
            break
        }
        return path
    }
}

/// Open contour for the copper line; the same curve closes to the top for the two masks.
private struct KutanaCopperFront: Shape {
    var progress: CGFloat
    var closesToTop: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let y = h * (-0.19 + progress * 1.38)
        let start = CGPoint(x: -1, y: y + h * 0.026)
        let end = CGPoint(x: w + 1, y: y - h * 0.105)
        var path = Path()
        path.move(to: start)
        path.addCurve(
            to: end,
            control1: CGPoint(x: w * 0.27, y: y + h * 0.12),
            control2: CGPoint(x: w * 0.66, y: y - h * 0.069)
        )
        if closesToTop {
            path.addLine(to: CGPoint(x: end.x, y: min(-h, y - h)))
            path.addLine(to: CGPoint(x: start.x, y: min(-h, y - h)))
            path.closeSubpath()
        }
        return path
    }
}
#endif
