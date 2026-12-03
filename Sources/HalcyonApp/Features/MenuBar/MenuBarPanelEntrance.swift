import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// Staggered fade-and-rise used each time the menu bar popover opens.
struct PanelSectionEntrance<Content: View>: View {
    let appearanceID: Int
    let order: Int
    let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @State private var entered = false

    init(
        appearanceID: Int, order: Int,
        @ViewBuilder content: () -> Content
    ) {
        self.appearanceID = appearanceID
        self.order = order
        self.content = content()
    }

    var body: some View {
        content
            .opacity(entered ? 1 : 0)
            .offset(y: reduceMotion || entered ? 0 : 6)
            .onAppear {
                guard surfaceIsActive else {
                    entered = true
                    return
                }
                // ID 0 means no open transition was observed (the panel was built while already
                // showing); show it at once rather than waiting for a change that never comes.
                guard appearanceID > 0 else {
                    entered = true
                    return
                }
                if reduceMotion {
                    withAnimation(.easeInOut(duration: 0.15)) { entered = true }
                } else {
                    withAnimation(
                        DesignTokens.Motion.emphasized.delay(Double(order) * 0.035)
                    ) {
                        entered = true
                    }
                }
            }
            .onChange(of: surfaceIsActive) { active in
                if !active { entered = true }
            }
    }
}

struct PanelGlowEntrance: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    let statusAssessmentUpdates: SampledValue<StatusWordAssessment?>
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let appearanceID: Int
    @State private var visible = false

    var body: some View {
        PanelStatusGlow(
            statusAssessmentUpdates: statusAssessmentUpdates,
            snapshotUpdates: snapshotUpdates,
            height: 240)
            .opacity(visible ? 1 : 0)
            .onAppear {
                guard surfaceIsActive else {
                    visible = true
                    return
                }
                withAnimation(.easeInOut(duration: reduceMotion ? 0.15 : 0.4)) {
                    visible = true
                }
            }
            .onChange(of: appearanceID) { _ in
                guard !visible else { return }
                guard surfaceIsActive else {
                    visible = true
                    return
                }
                withAnimation(.easeInOut(duration: reduceMotion ? 0.15 : 0.4)) {
                    visible = true
                }
            }
            .onChange(of: surfaceIsActive) { active in
                if !active { visible = true }
            }
    }
}
