import AppKit
import SwiftUI

/// Shared native drawing surface. Sampling, pointer movement and layout are the only entry points;
/// there is intentionally no display link, timer, animation delegate or per-frame Swift callback.
struct ChartPlaybackSurface: NSViewRepresentable {
    let lines: [ChartPlaybackLine]
    let domain: ClosedRange<Date>
    let range: ClosedRange<Double>
    let interval: Double
    let active: Bool
    let reduceMotion: Bool
    let finalSample: Bool
    let fitsDataSpan: Bool
    let lineWidth: CGFloat
    var scanX: CGFloat? = nil
    var scanColor: NSColor = .clear
    var onHover: ((CGFloat?, Date?) -> Void)? = nil

    func makeNSView(context: Context) -> ChartPlaybackView { ChartPlaybackView() }

    func updateNSView(_ view: ChartPlaybackView, context: Context) {
        view.configure(lines: lines, domain: domain, range: range, interval: interval,
                       active: active, reduceMotion: reduceMotion, finalSample: finalSample,
                       fitsDataSpan: fitsDataSpan, lineWidth: lineWidth,
                       scanX: scanX, scanColor: scanColor, onHover: onHover)
    }

    static func dismantleNSView(_ view: ChartPlaybackView, coordinator: ()) { view.stop() }
}
