import AppKit

struct ChartPlaybackLine {
    let id: String
    let samples: [ChartPlaybackSample]
    let color: NSColor
    let dashed: Bool
    let coloring: ChartThresholdColoring?

    init(
        id: String, samples: [ChartPlaybackSample], color: NSColor, dashed: Bool,
        coloring: ChartThresholdColoring? = nil
    ) {
        self.id = id
        self.samples = samples
        self.color = color
        self.dashed = dashed
        self.coloring = coloring
    }
}
