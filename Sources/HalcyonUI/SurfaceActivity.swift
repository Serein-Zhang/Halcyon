import SwiftUI

private struct SurfaceIsActiveKey: EnvironmentKey {
    static var defaultValue: Bool { true }
}

private struct ReadingIntervalKey: EnvironmentKey {
    static var defaultValue: TimeInterval { 2 }
}

private struct ChartRendersFinalSampleKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

extension EnvironmentValues {
    /// False while the hosting window or popover is hidden or fully covered; pauses decorative motion.
    package var surfaceIsActive: Bool {
        get { self[SurfaceIsActiveKey.self] }
        set { self[SurfaceIsActiveKey.self] = newValue }
    }

    /// Seconds between samples. Live readings glide over one interval and charts trail the newest
    /// sample by one interval, so motion stays continuous between samples.
    package var readingInterval: TimeInterval {
        get { self[ReadingIntervalKey.self] }
        set { self[ReadingIntervalKey.self] = newValue }
    }

    /// Deterministic image capture: show all received samples without a playback buffer.
    /// Native views in an invisible/offscreen window also use this atomic mode automatically.
    package var chartRendersFinalSample: Bool {
        get { self[ChartRendersFinalSampleKey.self] }
        set { self[ChartRendersFinalSampleKey.self] = newValue }
    }
}
