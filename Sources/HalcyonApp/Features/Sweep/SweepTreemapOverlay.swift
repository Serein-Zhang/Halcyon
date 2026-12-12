import HalcyonPlatform
import QuickLook
import SwiftUI

/// Pointer movement updates only the floating label, not every tile in the map.
@MainActor
final class SweepMapPointerLocation: ObservableObject {
    @Published var value: CGPoint?
}

struct SweepQuickLookPreviewModifier: ViewModifier {
    @Binding var activeURL: URL?
    let targetURL: URL?

    func body(content: Content) -> some View {
        content
            .background {
                if let targetURL {
                    Button {
                        activeURL = targetURL
                    } label: {
                        Text(String(localized: "快速查看"))
                    }
                    .keyboardShortcut("y", modifiers: .command)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                }
            }
            .quickLookPreview($activeURL)
    }
}

struct SweepMapFloatingTooltip: View {
    @ObservedObject var location: SweepMapPointerLocation
    let pointer: SweepMapPointer
    let node: SweepNode
    let color: Color
    let targetFrame: CGRect
    let titleBandFrame: CGRect?
    let selectionMarkFrame: CGRect?
    let neighborTitleBands: [CGRect]
    let bounds: CGRect
    let referenceAllocated: Int64?
    let selectionState: SweepViewModel.NodeSelectionState
    let explanation: SweepSelectionExplanation?
    let isPreview: Bool
    var body: some View {
        SweepMapTooltipLayout(
            pointer: pointer, location: location.value, targetFrame: targetFrame,
            titleBandFrame: titleBandFrame, selectionMarkFrame: selectionMarkFrame,
            neighborTitleBands: neighborTitleBands) {
            SweepMapTooltip(
                node: node, color: color, referenceAllocated: referenceAllocated,
                selectionState: selectionState, explanation: explanation,
                isPreview: isPreview, maximumHeight: max(0, bounds.height - 16))
                .frame(width: max(0, min(280, bounds.width - 16)))
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
    }
}

/// Measures before placement, so the first rendered frame already fits near the pointed tile.
private struct SweepMapTooltipLayout: Layout {
    let pointer: SweepMapPointer
    let location: CGPoint?
    let targetFrame: CGRect
    let titleBandFrame: CGRect?
    let selectionMarkFrame: CGRect?
    let neighborTitleBands: [CGRect]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tooltip = subviews.first else { return }
        let width = max(0, min(280, bounds.width - 16))
        let tooltipProposal = ProposedViewSize(width: width, height: max(0, bounds.height - 16))
        let size = tooltip.sizeThatFits(tooltipProposal)
        let placement = SweepMapTooltipPlacement.frame(
            tooltipSize: size, mapBounds: bounds, targetFrame: targetFrame,
            location: pointer.source == .pointer ? location : nil,
            titleBand: titleBandFrame, selectionMark: selectionMarkFrame,
            neighborTitleBands: neighborTitleBands)
        tooltip.place(at: placement.origin, anchor: .topLeading, proposal: tooltipProposal)
    }
}

