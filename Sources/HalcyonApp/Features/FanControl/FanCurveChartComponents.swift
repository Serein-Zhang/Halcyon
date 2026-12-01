import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI

/// Output-colored handles become accent-colored when selected or held.
struct PointHandle: View {
    enum Emphasis {
        case normal, hovered, selected, dragging
    }

    let emphasis: Emphasis
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = emphasis == .selected || emphasis == .dragging
        let diameter: CGFloat = emphasis == .normal ? 10 : 12
        let halo: CGFloat = emphasis == .dragging ? 28 : 22
        ZStack {
            if emphasis != .normal {
                Circle()
                    .fill(
                        (active ? DesignTokens.Colors.accent : curveTint).opacity(
                            emphasis == .dragging ? 0.26 : 0.16)
                    )
                    .frame(width: halo, height: halo)
            }
            Circle()
                .fill(active ? DesignTokens.Colors.accent : DesignTokens.Colors.surface)
                .frame(width: diameter, height: diameter)
            Circle()
                .strokeBorder(active ? DesignTokens.Colors.surface : curveTint, lineWidth: 2)
                .frame(width: diameter, height: diameter)
        }
        .frame(width: 30, height: 30)
        .animation(
            DesignTokens.Motion.animation(for: .quick, reduceMotion: reduceMotion),
            value: emphasis)
    }
}

/// The estimated curve target stays distinct from editable handles. While a point is being moved
/// its halo steps back, so the moving point is the one emphasized mark.
struct OutputMarker: View {
    var quiet = false

    var body: some View {
        ZStack {
            Circle().fill(curveTint.opacity(quiet ? 0.12 : 0.3))
                .frame(width: quiet ? 14 : 22, height: quiet ? 14 : 22)
            Circle().fill(curveTint).frame(width: 9, height: 9)
            Circle().strokeBorder(DesignTokens.Colors.surface, lineWidth: 1.5).frame(
                width: 9, height: 9)
        }
        .frame(width: 20, height: 20)
    }
}

/// Exact values for the dragged, hovered, or keyboard-selected point, in that order.
struct ValueBubble: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                DesignTokens.Colors.floatingSurface,
                in: RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            }
            .shadow(color: DesignTokens.Colors.floatingShadow, radius: 8, y: 3)
            .fixedSize()
    }
}

enum Grab: Equatable {
    case none, idle, active
}

/// An open hand over a point the pointer can grab, a closed one while dragging it.
struct GrabCursor: ViewModifier {
    let grab: Grab

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(
                grab == .active ? .grabActive : grab == .idle ? .grabIdle : nil)
        } else {
            content.modifier(PushedGrabCursor(grab: grab))
        }
    }
}

/// macOS 13–14: push the hand while it applies, and always pop what was pushed.
private struct PushedGrabCursor: ViewModifier {
    let grab: Grab
    @State private var pushed = Grab.none

    func body(content: Content) -> some View {
        content
            .onChange(of: grab) { sync($0) }
            .onDisappear { sync(.none) }
    }

    private func sync(_ wanted: Grab) {
        guard wanted != pushed else { return }
        if pushed != .none { NSCursor.pop() }
        switch wanted {
        case .none: break
        case .idle: NSCursor.openHand.push()
        case .active: NSCursor.closedHand.push()
        }
        pushed = wanted
    }
}

enum FanCurveKeyboard {
    enum Key {
        case left, right, up, down, previous, next, delete, escape
    }

    static func apply(
        _ key: Key, shift: Bool = false, points: [FanCurvePoint], selection: Int?
    ) -> (points: [FanCurvePoint], selection: Int?) {
        let index = selection.flatMap { points.indices.contains($0) ? $0 : nil }
        switch key {
        case .escape:
            return (points, nil)
        case .delete:
            guard let index, let removed = FanCurveEditing.removing(points, at: index)
            else { return (points, index) }
            return (removed, nil)
        case .previous, .next:
            guard let index else {
                return (points, key == .next ? points.indices.first : points.indices.last)
            }
            let destination = index + (key == .next ? 1 : -1)
            return (points, points.indices.contains(destination) ? destination : index)
        case .left, .right, .up, .down:
            // After clearing a selection, the next arrow selects a point without changing it.
            guard let index else { return (points, points.indices.first) }
            let step = shift ? 5.0 : 1.0
            var target = points[index]
            if key == .left || key == .right {
                target.celsius += key == .right ? step : -step
            } else {
                target.percent += key == .up ? step : -step
            }
            return (FanCurveEditing.moving(points, index: index, to: target), index)
        }
    }
}

struct FanCurveFocus {
    private var pointerFocused = false

    mutating func pointerDidFocus() { pointerFocused = true }
    mutating func keyboardDidEdit() { pointerFocused = false }

    mutating func didChange(isFocused: Bool) {
        if !isFocused { pointerFocused = false }
    }

    func showsRing(isFocused: Bool) -> Bool {
        isFocused && !pointerFocused
    }
}

enum FanCurveTemperatureTicks {
    private static let candidateSteps = [10, 30, 90]
    private static let celsiusTicks = Array(
        stride(
            from: FanCurveEditing.temperatureRange.lowerBound,
            through: FanCurveEditing.temperatureRange.upperBound,
            by: Double(candidateSteps[0])))
    private static let celsiusWidths = labelWidths(unit: .celsius)
    private static let fahrenheitWidths = labelWidths(unit: .fahrenheit)

    static func label(displayValue: Double, unit: TemperatureUnit) -> String {
        "\(Int(displayValue.rounded()))\(unit.symbol)"
    }

    /// The first and last labels face inward; all intermediate labels are centered on their tick.
    /// The chart places them exactly so (`FanCurveChart` offsets each label by these widths).
    static func celsius(forPlotWidth width: CGFloat, unit: TemperatureUnit) -> [Double] {
        let widths = unit == .celsius ? celsiusWidths : fahrenheitWidths
        let last = celsiusTicks.count - 1
        for step in candidateSteps {
            let indices = stride(from: 0, through: last, by: step / candidateSteps[0])
            var previousRight = -CGFloat.infinity
            let fits = indices.allSatisfy { index in
                let center = width * CGFloat(index) / CGFloat(last)
                let labelWidth = widths[index]
                let left = index == 0 ? center : center - labelWidth * (index == last ? 1 : 0.5)
                guard left - previousRight >= minimumGap else { return false }
                previousRight = left + labelWidth
                return true
            }
            if fits { return indices.map { celsiusTicks[$0] } }
        }
        // Before layout (or when even the two edge labels cannot fit), keep both endpoints.
        let range = FanCurveEditing.temperatureRange
        return [range.lowerBound, range.upperBound]
    }

    /// Labels closer than this read as one run of numbers.
    private static let minimumGap: CGFloat = 12

    /// The width of a tick label in the chart's label font.
    static func width(of text: String) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: DesignTokens.TypeSize.metadata, weight: .medium)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private static func labelWidths(unit: TemperatureUnit) -> [CGFloat] {
        celsiusTicks.map { width(of: label(displayValue: unit.value(fromCelsius: $0), unit: unit)) }
    }
}
