import AppKit

struct ChartPlaybackLine {
    let id: String
    let samples: [ChartPlaybackSample]
    let color: NSColor
    let dashed: Bool
}
