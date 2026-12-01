#if KUTANA_NATIVE_CANDIDATE
import SwiftUI

struct KutanaCatalogueActionRail<Filter: View, Bell: View, Publish: View>: View {
    private enum Slot: Hashable { case filter, bell, publish }

    let showsBell: Bool
    @ViewBuilder var filter: () -> Filter
    @ViewBuilder var bell: () -> Bell
    @ViewBuilder var publish: () -> Publish

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var marked: Slot = .bell
    @Namespace private var reflection

    private var slots: [Slot] { showsBell ? [.filter, .bell, .publish] : [.filter, .publish] }
    private var current: Slot { slots.contains(marked) ? marked : .filter }

    var body: some View {
        HStack(spacing: 0) {
            item(.filter) { filter() }
            if showsBell { item(.bell) { bell() } }
            item(.publish) { publish() }
        }
        .padding(.horizontal, 2)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.13), lineWidth: 0.5).allowsHitTesting(false) }
        .contentShape(Capsule())
        .highPriorityGesture(DragGesture(minimumDistance: 14).onEnded { value in
            let x = value.translation.width
            guard abs(x) > abs(value.translation.height),
                  let index = slots.firstIndex(of: current) else { return }
            marked = slots[min(slots.count - 1, max(0, index + (x > 0 ? 1 : -1)))]
        })
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: current)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kutana-catalogue-action-rail")
    }

    private func item<V: View>(_ slot: Slot, @ViewBuilder content: () -> V) -> some View {
        ZStack {
            if current == slot {
                Capsule()
                    .fill(.thinMaterial)
                    .overlay { Capsule().strokeBorder(Color.white.opacity(0.37), lineWidth: 0.7) }
                    .padding(3)
                    .matchedGeometryEffect(id: "catalogue-action-reflection", in: reflection)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            content()
                .frame(width: 44, height: 44)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
        }
        .frame(width: 44, height: 44)
    }
}
#endif
