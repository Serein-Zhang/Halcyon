import AppKit
import CoreFoundation
import SwiftUI

struct SidebarWidthPreferences {
    static let key = "halcyon.mainWindow.sidebarWidth.v1"
    static let minimum: CGFloat = 200
    static let defaultWidth: CGFloat = 220
    static let maximum: CGFloat = 320
    static let detailMinimum: CGFloat = 560

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func normalized(_ width: CGFloat) -> CGFloat {
        guard width.isFinite else { return defaultWidth }
        return min(max(width, minimum), maximum)
    }

    var width: CGFloat {
        guard let value = defaults.object(forKey: Self.key) as? NSNumber,
            CFGetTypeID(value) != CFBooleanGetTypeID()
        else { return Self.defaultWidth }
        return Self.normalized(CGFloat(value.doubleValue))
    }

    func saveDraggedWidth(_ width: CGFloat) {
        guard width.isFinite, (Self.minimum...Self.maximum).contains(width) else { return }
        guard (defaults.object(forKey: Self.key) as? NSNumber)?.doubleValue != Double(width) else {
            return
        }
        defaults.set(Double(width), forKey: Self.key)
    }
}

/// A split's layout notifications also occur during window resizing and restoration.
struct SidebarWidthDrag {
    let initialWidth: CGFloat
    let initialSplitWidth: CGFloat
    var didMove = false

    mutating func accepts(
        width: CGFloat, splitWidth: CGFloat, dividerIndex: Int?, mouseIsDown: Bool,
        isCollapsed: Bool, isWindowResizing: Bool
    ) -> Bool {
        guard dividerIndex == 0, mouseIsDown, !isCollapsed, !isWindowResizing,
            abs(splitWidth - initialSplitWidth) <= 0.5, width.isFinite,
            (SidebarWidthPreferences.minimum...SidebarWidthPreferences.maximum).contains(width)
        else { return false }
        if abs(width - initialWidth) > 0.5 { didMove = true }
        return didMove
    }
}

/// Observes the system split view without replacing its delegate or its sidebar toggle.
struct SidebarWidthObserver: NSViewRepresentable {
    let initialWidth: CGFloat
    let persistsChanges: Bool

    func makeNSView(context: Context) -> NSView {
        SidebarWidthObserverView(initialWidth: initialWidth, persistsChanges: persistsChanges)
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? SidebarWidthObserverView)?.attachIfPossible()
    }

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view as? SidebarWidthObserverView)?.detach()
    }
}

@MainActor
private final class SidebarWidthObserverView: NSView {
    private let initialWidth: CGFloat
    private let persistsChanges: Bool
    private let preferences = SidebarWidthPreferences()
    private weak var split: NSSplitView?
    private weak var sidebar: NSView?
    private var resizeObserver: NSObjectProtocol?
    private var mouseMonitor: Any?
    private var drag: SidebarWidthDrag?
    private var restored = false
    private var restoring = false
    private var restoreScheduled = false
    private var pendingWidth: CGFloat?
    private var saveWorkItem: DispatchWorkItem?

    init(initialWidth: CGFloat, persistsChanges: Bool) {
        self.initialWidth = initialWidth
        self.persistsChanges = persistsChanges
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { return nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            detach()
        } else {
            attachIfPossible()
            DispatchQueue.main.async { [weak self] in self?.attachIfPossible() }
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        attachIfPossible()
    }

    override func layout() {
        super.layout()
        attachIfPossible()
    }

    func attachIfPossible() {
        guard window != nil else { return }
        var child: NSView = self
        while let parent = child.superview {
            if let candidate = parent as? NSSplitView, candidate.isVertical,
                candidate.arrangedSubviews.count == 2,
                candidate.arrangedSubviews.contains(where: { $0 === child })
            {
                if split !== candidate || sidebar !== child {
                    detach()
                    split = candidate
                    sidebar = child
                    resizeObserver = NotificationCenter.default.addObserver(
                        forName: NSSplitView.didResizeSubviewsNotification,
                        object: candidate, queue: .main
                    ) { [weak self] notification in
                        let dividerIndex = (notification.userInfo?["NSSplitViewDividerIndex"]
                            as? NSNumber)?.intValue
                        MainActor.assumeIsolated { self?.splitDidResize(dividerIndex: dividerIndex) }
                    }
                    if persistsChanges {
                        mouseMonitor = NSEvent.addLocalMonitorForEvents(
                            matching: [.leftMouseDown, .leftMouseUp]
                        ) { [weak self] event in
                            MainActor.assumeIsolated { self?.observeMouse(event) }
                            return event
                        }
                    }
                }
                scheduleRestore()
                return
            }
            child = parent
        }
    }

    func detach() {
        flushPendingWidth()
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        resizeObserver = nil
        mouseMonitor = nil
        split = nil
        sidebar = nil
        drag = nil
        restored = false
        restoring = false
        restoreScheduled = false
    }

    private func scheduleRestore() {
        guard !restored, !restoreScheduled else { return }
        restoreScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.restoreScheduled = false
            self.restoreIfReady()
        }
    }

    private func restoreIfReady() {
        guard !restored, let split, let sidebar, sidebar.window != nil,
            split.arrangedSubviews.count == 2,
            !split.isSubviewCollapsed(sidebar), sidebar.frame.width > 1,
            let other = split.arrangedSubviews.first(where: { $0 !== sidebar }),
            other.frame.width > 1, !split.inLiveResize
        else { return }

        // Read again after reattachment: a user drag may have occurred before a collapse.
        let desiredWidth = persistsChanges ? preferences.width : initialWidth
        let available = split.bounds.width - split.dividerThickness
            - SidebarWidthPreferences.detailMinimum
        guard desiredWidth <= available else { return }
        restored = true
        guard abs(sidebar.frame.width - desiredWidth) > 0.5 else { return }
        let position = sidebar.frame.midX < other.frame.midX
            ? sidebar.frame.minX + desiredWidth : sidebar.frame.maxX - desiredWidth
        restoring = true
        split.setPosition(position, ofDividerAt: 0)
        restoring = false
    }

    private func observeMouse(_ event: NSEvent) {
        if event.type == .leftMouseUp {
            flushPendingWidth()
            drag = nil
            return
        }
        drag = nil
        guard event.clickCount == 1, let split, let sidebar, event.window === window,
            !split.isSubviewCollapsed(sidebar), !split.inLiveResize,
            let other = split.arrangedSubviews.first(where: { $0 !== sidebar })
        else { return }

        let left = sidebar.frame.midX < other.frame.midX ? sidebar : other
        let right = left === sidebar ? other : sidebar
        let point = split.convert(event.locationInWindow, from: nil)
        // The system may extend the divider's effective hit area beyond its drawn width.
        let hitArea = NSRect(
            x: min(left.frame.maxX, right.frame.minX) - 8, y: split.bounds.minY,
            width: abs(right.frame.minX - left.frame.maxX) + 16, height: split.bounds.height)
        guard hitArea.contains(point) else { return }
        drag = SidebarWidthDrag(initialWidth: sidebar.frame.width, initialSplitWidth: split.bounds.width)
        // A pending initial restore must not override a drag the user has already started.
        restored = true
    }

    private func splitDidResize(dividerIndex: Int?) {
        guard let split, let sidebar else { return }
        if !restored { scheduleRestore() }
        guard persistsChanges, !restoring, var drag else { return }
        let acceptsWidth = drag.accepts(
            width: sidebar.frame.width, splitWidth: split.bounds.width,
            dividerIndex: dividerIndex, mouseIsDown: NSEvent.pressedMouseButtons & 1 != 0,
            isCollapsed: split.isSubviewCollapsed(sidebar), isWindowResizing: split.inLiveResize)
        self.drag = drag
        guard acceptsWidth else { return }
        pendingWidth = sidebar.frame.width
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flushPendingWidth() }
        }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200), execute: work)
    }

    private func flushPendingWidth() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        guard let pendingWidth else { return }
        self.pendingWidth = nil
        preferences.saveDraggedWidth(pendingWidth)
    }
}
