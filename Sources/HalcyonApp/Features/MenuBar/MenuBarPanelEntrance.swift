import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

enum PanelEntranceMotion {
    static let stagger: Double = 0.035
    static let maximumOrder = 5
    static let rise: CGFloat = 6

    /// 显示中或减少动态时为 0，否则为 rise。
    static func offset(revealed: Bool, reduceMotion: Bool) -> CGFloat {
        revealed || reduceMotion ? 0 : rise
    }

    /// order 夹到 0...maximumOrder 后乘 stagger。
    static func delay(order: Int) -> Double {
        Double(min(max(order, 0), maximumOrder)) * stagger
    }

    /// 隐藏时瞬间复位；减少动态时 easeInOut 0.15 且无延迟，否则使用 emphasized 延迟。
    static func animation(order: Int, revealed: Bool, reduceMotion: Bool) -> Animation? {
        guard revealed else { return nil }
        if reduceMotion { return .easeInOut(duration: 0.15) }
        return DesignTokens.Motion.emphasized.delay(delay(order: order))
    }
}

struct PanelSectionEntrance<Content: View>: View {
    let revealed: Bool
    let order: Int
    let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        revealed: Bool, order: Int,
        @ViewBuilder content: () -> Content
    ) {
        self.revealed = revealed
        self.order = order
        self.content = content()
    }

    var body: some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: PanelEntranceMotion.offset(
                revealed: revealed, reduceMotion: reduceMotion))
            .animation(
                PanelEntranceMotion.animation(
                    order: order, revealed: revealed, reduceMotion: reduceMotion),
                value: revealed)
    }
}

struct PanelGlowEntrance: View {
    let statusAssessmentUpdates: SampledValue<StatusWordAssessment?>
    let revealed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PanelStatusGlow(
            statusAssessmentUpdates: statusAssessmentUpdates,
            height: 200)
            .opacity(revealed ? 1 : 0)
            .animation(
                revealed ? .easeInOut(duration: reduceMotion ? 0.15 : 0.4) : nil,
                value: revealed)
    }
}
