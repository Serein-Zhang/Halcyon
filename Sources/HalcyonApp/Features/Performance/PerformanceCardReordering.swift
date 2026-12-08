import AppKit
import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class PerformanceReorderController: ObservableObject {
    @Published private(set) var dragging: PerformanceModuleKind?
    @Published private(set) var isDropActive = false

    fileprivate let indicator = PerformanceDropIndicatorState()

    fileprivate func beginDragging(_ kind: PerformanceModuleKind) {
        dragging = kind
        isDropActive = true
        indicator.clearTarget()
    }

    fileprivate func enterDrop() {
        guard dragging != nil, !isDropActive else { return }
        isDropActive = true
    }

    fileprivate func exitDrop() {
        guard isDropActive else { return }
        isDropActive = false
    }

    fileprivate func finishDragging() {
        dragging = nil
        isDropActive = false
        indicator.clearTarget()
    }
}

enum PerformanceDropEdge: Equatable {
    case top
    case bottom
}

struct PerformanceDropTarget: Equatable {
    let hovered: PerformanceModuleKind
    let edge: PerformanceDropEdge
    let insertBefore: PerformanceModuleKind?
}

enum PerformanceDropResolver {
    static func target(
        at point: CGPoint,
        dragging: PerformanceModuleKind,
        frames: [PerformanceModuleKind: CGRect],
        order: [PerformanceModuleKind]
    ) -> PerformanceDropTarget? {
        guard let sourceIndex = order.firstIndex(of: dragging) else { return nil }

        var hovered: PerformanceModuleKind?
        var nearestDistance: CGFloat = .greatestFiniteMagnitude
        for kind in order {
            guard let frame = frames[kind] else { continue }
            if frame.contains(point) {
                hovered = kind
                break
            }

            let dx = max(0, max(frame.minX - point.x, point.x - frame.maxX))
            let dy = max(0, max(frame.minY - point.y, point.y - frame.maxY))
            let distance = dx * dx + dy * dy
            if distance < nearestDistance {
                nearestDistance = distance
                hovered = kind
            }
        }
        guard let hovered, let hoveredIndex = order.firstIndex(of: hovered),
            let frame = frames[hovered]
        else { return nil }

        let edge: PerformanceDropEdge = point.y < frame.midY ? .top : .bottom
        let rawInsertionIndex = hoveredIndex + (edge == .bottom ? 1 : 0)
        let insertionIndex = rawInsertionIndex > sourceIndex ? rawInsertionIndex - 1 : rawInsertionIndex
        guard insertionIndex != sourceIndex else { return nil }

        var indexAfterRemovingDragged = 0
        var insertBefore: PerformanceModuleKind?
        for kind in order where kind != dragging {
            if indexAfterRemovingDragged == insertionIndex {
                insertBefore = kind
                break
            }
            indexAfterRemovingDragged += 1
        }
        return PerformanceDropTarget(hovered: hovered, edge: edge, insertBefore: insertBefore)
    }
}

@MainActor
fileprivate final class PerformanceDropIndicatorState: ObservableObject {
    @Published private(set) var target: PerformanceDropTarget?
    private(set) var frames: [PerformanceModuleKind: CGRect] = [:]

    func updateFrames(_ frames: [PerformanceModuleKind: CGRect]) {
        self.frames = frames
    }

    func updateTarget(
        at point: CGPoint, dragging: PerformanceModuleKind, order: [PerformanceModuleKind]
    ) {
        let next = PerformanceDropResolver.target(
            at: point, dragging: dragging, frames: frames, order: order)
        guard next != target else { return }
        target = next
    }

    func clearTarget() {
        guard target != nil else { return }
        target = nil
    }
}

private struct PerformanceCardFramePreferenceKey: PreferenceKey {
    static let defaultValue: [PerformanceModuleKind: CGRect] = [:]

    static func reduce(
        value: inout [PerformanceModuleKind: CGRect],
        nextValue: () -> [PerformanceModuleKind: CGRect]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private enum PerformanceCardCoordinateSpace {
    static let name = "performance-card-reordering"
}

private struct PerformanceReorderableCardModifier: ViewModifier {
    let kind: PerformanceModuleKind
    @Binding var layout: PerformanceLayoutConfiguration
    @ObservedObject var controller: PerformanceReorderController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isHandleHovered = false

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: PerformanceCardFramePreferenceKey.self,
                        value: [kind: geometry.frame(in: .named(PerformanceCardCoordinateSpace.name))])
                }
            }
            .overlay(alignment: .top) {
                Capsule(style: .continuous)
                    .fill(DesignTokens.Colors.textTertiary)
                    .frame(width: 28, height: 4)
                    .frame(width: 44, height: 20)
                    .contentShape(Rectangle())
                    .padding(.top, 4)
                    .opacity(isHovered ? 0.5 : 0)
                    .animation(
                        DesignTokens.Motion.animation(
                            for: isHovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
                        value: isHovered)
                    .modifier(GrabCursor(grab: isHandleHovered ? .idle : .none))
                    .onHover { isHandleHovered = $0 }
                    .accessibilityHidden(true)
            }
            .onHover { isHovered = $0 }
            .onDrag {
                controller.beginDragging(kind)
                return NSItemProvider(object: kind.rawValue as NSString)
            } preview: {
                content
            }
            .opacity(controller.dragging == kind && controller.isDropActive ? 0.45 : 1)
            .contextMenu {
                Button("上移") { move(by: -1) }
                    .disabled(!layout.canMove(kind, by: -1))
                Button("下移") { move(by: 1) }
                    .disabled(!layout.canMove(kind, by: 1))
                Button("移到最前") { moveToStart() }
                    .disabled(layout.order.first == kind)
                Button("移到最后") { moveToEnd() }
                    .disabled(layout.order.last == kind)
                Divider()
                Button("恢复默认顺序") { restoreDefaults() }
                    .disabled(layout.isStandard)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(kind.title)
            .accessibilityAction(named: Text("上移")) { move(by: -1) }
            .accessibilityAction(named: Text("下移")) { move(by: 1) }
            .accessibilityAction(named: Text("恢复默认顺序")) { restoreDefaults() }
    }

    private func move(by offset: Int) {
        updateLayout { $0.move(kind, by: offset) }
    }

    private func moveToStart() {
        updateLayout { $0.moveToStart(kind) }
    }

    private func moveToEnd() {
        updateLayout { $0.moveToEnd(kind) }
    }

    private func restoreDefaults() {
        updateLayout { $0 = .standard }
    }

    private func updateLayout(_ update: (inout PerformanceLayoutConfiguration) -> Void) {
        let oldValue = layout
        var newValue = oldValue
        update(&newValue)
        guard newValue != oldValue else { return }
        withAnimation(reduceMotion ? nil : DesignTokens.Motion.standard) {
            layout = newValue
        }
        announcePerformanceCardPosition(kind, in: newValue.order)
    }
}

private struct PerformanceDropIndicatorLayer: View {
    @ObservedObject var state: PerformanceDropIndicatorState

    var body: some View {
        GeometryReader { _ in
            if let target = state.target, let frame = state.frames[target.hovered] {
                let y = target.edge == .top
                    ? frame.minY - DesignTokens.Spacing.cardGap / 2
                    : frame.maxY + DesignTokens.Spacing.cardGap / 2
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(DesignTokens.Colors.accent)
                    .frame(width: frame.width, height: 3)
                    .position(x: frame.midX, y: y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PerformanceCardDropDelegate: DropDelegate {
    @Binding var layout: PerformanceLayoutConfiguration
    let controller: PerformanceReorderController
    let indicator: PerformanceDropIndicatorState
    let reduceMotion: Bool

    func validateDrop(info: DropInfo) -> Bool {
        controller.dragging != nil
    }

    func dropEntered(info: DropInfo) {
        controller.enterDrop()
        updateTarget(at: info.location)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard controller.dragging != nil else {
            indicator.clearTarget()
            return DropProposal(operation: .cancel)
        }
        controller.enterDrop()
        updateTarget(at: info.location)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        controller.exitDrop()
        indicator.clearTarget()
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let dragging = controller.dragging else {
            controller.finishDragging()
            return false
        }
        updateTarget(at: info.location)
        if let target = indicator.target {
            var newLayout = layout
            newLayout.move(dragging, before: target.insertBefore)
            if newLayout != layout {
                withAnimation(reduceMotion ? nil : DesignTokens.Motion.standard) {
                    layout = newLayout
                }
                announcePerformanceCardPosition(dragging, in: newLayout.order)
            }
        }
        controller.finishDragging()
        return true
    }

    private func updateTarget(at point: CGPoint) {
        guard let dragging = controller.dragging else {
            indicator.clearTarget()
            return
        }
        indicator.updateTarget(at: point, dragging: dragging, order: layout.order)
    }
}

private func announcePerformanceCardPosition(
    _ kind: PerformanceModuleKind, in order: [PerformanceModuleKind]
) {
    guard let index = order.firstIndex(of: kind) else { return }
    let announcement = String(localized: "已移到第 \(index + 1) 位")
    if #available(macOS 14.0, *) {
        AccessibilityNotification.Announcement(announcement).post()
    } else if let app = NSApp {
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: announcement,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
    }
}

private struct PerformanceReorderContainerModifier: ViewModifier {
    @Binding var layout: PerformanceLayoutConfiguration
    let controller: PerformanceReorderController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: PerformanceCardCoordinateSpace.name)
            .onPreferenceChange(PerformanceCardFramePreferenceKey.self) {
                controller.indicator.updateFrames($0)
            }
            .overlay {
                PerformanceDropIndicatorLayer(state: controller.indicator)
            }
            .onDrop(
                of: [.text],
                delegate: PerformanceCardDropDelegate(
                    layout: $layout, controller: controller,
                    indicator: controller.indicator, reduceMotion: reduceMotion))
            .animation(
                reduceMotion ? nil : DesignTokens.Motion.standard,
                value: layout.order)
    }
}

extension View {
    func performanceReorderable(
        _ kind: PerformanceModuleKind,
        layout: Binding<PerformanceLayoutConfiguration>,
        controller: PerformanceReorderController
    ) -> some View {
        modifier(
            PerformanceReorderableCardModifier(
                kind: kind, layout: layout, controller: controller))
    }

    func performanceReorderContainer(
        layout: Binding<PerformanceLayoutConfiguration>,
        controller: PerformanceReorderController
    ) -> some View {
        modifier(
            PerformanceReorderContainerModifier(
                layout: layout, controller: controller))
    }
}
