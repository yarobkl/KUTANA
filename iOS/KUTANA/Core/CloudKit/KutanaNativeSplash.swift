#if KUTANA_NATIVE_CANDIDATE
import SwiftUI
import UIKit

/// The catalogue remains mounted and keeps its own layout and system tab bar.
struct KutanaNativeLaunch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var complete = false

    var body: some View {
        KutanaCloudPreview()
            .allowsHitTesting(complete || reduceMotion)
            .accessibilityHidden(!complete && !reduceMotion)
            .overlay {
                if !complete && !reduceMotion {
                    KutanaMarketOpening { complete = true }
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: reduceMotion, initial: true) { _, reduced in
                if reduced { complete = true }
            }
    }
}

private struct KutanaMarketOpening: View {
    let finish: () -> Void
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
            let mark = min(CGFloat(84), size.width * 0.205)
            let titleY = size.height * 0.628
            let start = CGPoint(x: size.width * 0.5, y: titleY + 24)
            ZStack {
                // Cut only the transient overlay, never the underlying native view.
                ZStack {
                    photo(size)
                    brand(mark: mark, size: size, titleY: titleY)
                        .opacity(brandOpacity)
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
            LinearGradient(stops: [
                .init(color: .black.opacity(0.23), location: 0),
                .init(color: .black.opacity(0.07), location: 0.34),
                .init(color: .black.opacity(0.29), location: 0.62),
                .init(color: .black.opacity(0.12), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
    }

    @ViewBuilder private func brand(mark: CGFloat, size: CGSize, titleY: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: mark * 0.24, style: .continuous)
            .fill(KutanaTheme.warmGradient)
            .overlay {
                // Use the approved original mark silhouette, not a new typeface.
                Image("KutanaOpeningMark")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(KutanaTheme.ink)
                    .padding(mark * 0.22)
            }
            .frame(width: mark, height: mark)
            .position(x: size.width / 2, y: titleY - mark * 0.69)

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
    }

    @MainActor private func animate() async {
        do {
            try await Task.sleep(for: .milliseconds(240))
            withAnimation(.easeInOut(duration: 0.82)) { word = 1 }
            try await Task.sleep(for: .milliseconds(1030))
            withAnimation(.easeInOut(duration: 0.53)) { lead = 1 }
            try await Task.sleep(for: .milliseconds(95))
            withAnimation(.easeOut(duration: 0.37)) { brandOpacity = 0 }
            try await Task.sleep(for: .milliseconds(330))
            withAnimation(.easeOut(duration: 0.26)) { revealSearch = 1 }
            withAnimation(.easeInOut(duration: 0.52)) { outline = 1 }
            withAnimation(.easeInOut(duration: 0.52).delay(0.12)) { curtain = 0 }
            try await Task.sleep(for: .milliseconds(490))
            withAnimation(.easeOut(duration: 0.22)) { inkOpacity = 0 }
            try await Task.sleep(for: .milliseconds(225))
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
        let edge = CGPoint(x: box.minX, y: left.y)
        var path = Path()
        if isLead {
            let gutter = max(5, box.minX - 8)
            path.move(to: start)
            path.addCurve(to: edge,
                          control1: CGPoint(x: gutter, y: start.y + 7),
                          control2: CGPoint(x: gutter, y: edge.y + 25))
        } else {
            path.move(to: edge)
            path.addArc(center: left, radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            path.addLine(to: CGPoint(x: right.x, y: box.minY))
            path.addArc(center: right, radius: r, startAngle: .degrees(270), endAngle: .degrees(90), clockwise: false)
            path.addLine(to: CGPoint(x: left.x, y: box.minY + r * 2))
            path.addArc(center: left, radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            path.closeSubpath()
        }
        return path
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
