import SwiftUI

private struct SurfaceIsActiveKey: EnvironmentKey {
    static var defaultValue: Bool { true }
}

private struct ReadingIntervalKey: EnvironmentKey {
    static var defaultValue: TimeInterval { 2 }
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
}
