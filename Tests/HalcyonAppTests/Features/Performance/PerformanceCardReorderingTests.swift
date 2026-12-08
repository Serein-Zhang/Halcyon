import Foundation
import HalcyonCore
import Testing

@testable import HalcyonApp

@Suite
struct PerformanceCardReorderingTests {
    @Test
    func upperHalfInsertsBeforeHoveredCard() {
        let order = PerformanceModuleKind.defaults
        let target = PerformanceDropResolver.target(
            at: CGPoint(x: 50, y: 25), dragging: .network,
            frames: [.memory: CGRect(x: 0, y: 0, width: 100, height: 100)],
            order: order)

        #expect(target == PerformanceDropTarget(hovered: .memory, edge: .top, insertBefore: .memory))
    }

    @Test
    func lowerHalfInsertsAfterHoveredCard() {
        let order = PerformanceModuleKind.defaults
        let target = PerformanceDropResolver.target(
            at: CGPoint(x: 50, y: 75), dragging: .cpu,
            frames: [.memory: CGRect(x: 0, y: 0, width: 100, height: 100)],
            order: order)

        #expect(target == PerformanceDropTarget(hovered: .memory, edge: .bottom, insertBefore: .gpu))
    }

    @Test
    func pointInGapChoosesNearestCard() {
        let order = PerformanceModuleKind.defaults
        let target = PerformanceDropResolver.target(
            at: CGPoint(x: 108, y: 30), dragging: .network,
            frames: [
                .memory: CGRect(x: 0, y: 0, width: 100, height: 100),
                .gpu: CGRect(x: 120, y: 0, width: 100, height: 100),
            ],
            order: order)

        #expect(target?.hovered == .memory)
        #expect(target?.edge == .top)
        #expect(target?.insertBefore == .memory)
    }

    @Test
    func droppingIntoOriginalPositionHasNoTarget() {
        let order = PerformanceModuleKind.defaults
        let target = PerformanceDropResolver.target(
            at: CGPoint(x: 50, y: 25), dragging: .gpu,
            frames: [.gpu: CGRect(x: 0, y: 0, width: 100, height: 100)],
            order: order)

        #expect(target == nil)
    }

    @Test
    func twoColumnTargetsResolveIndependentlyOnLeftAndRight() {
        let order = PerformanceModuleKind.defaults
        let frames: [PerformanceModuleKind: CGRect] = [
            .memory: CGRect(x: 0, y: 0, width: 100, height: 80),
            .gpu: CGRect(x: 116, y: 0, width: 100, height: 80),
        ]
        let left = PerformanceDropResolver.target(
            at: CGPoint(x: 50, y: 20), dragging: .network, frames: frames, order: order)
        let right = PerformanceDropResolver.target(
            at: CGPoint(x: 166, y: 20), dragging: .network, frames: frames, order: order)

        #expect(left?.hovered == .memory)
        #expect(left?.insertBefore == .memory)
        #expect(right?.hovered == .gpu)
        #expect(right?.insertBefore == .gpu)
    }

    @Test
    func fullWidthCardUsesTheSameVerticalInsertionRule() {
        let order = PerformanceModuleKind.defaults
        let target = PerformanceDropResolver.target(
            at: CGPoint(x: 500, y: 60), dragging: .network,
            frames: [.cpu: CGRect(x: 0, y: 0, width: 1_000, height: 80)],
            order: order)

        #expect(target == PerformanceDropTarget(hovered: .cpu, edge: .bottom, insertBefore: .memory))
    }
}
