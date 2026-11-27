import SwiftUI

private struct SurfaceIsActiveKey: EnvironmentKey {
    static var defaultValue: Bool { true }
}

extension EnvironmentValues {
    /// False while the hosting window or popover is hidden or fully covered; pauses decorative motion.
    package var surfaceIsActive: Bool {
        get { self[SurfaceIsActiveKey.self] }
        set { self[SurfaceIsActiveKey.self] = newValue }
    }
}
