import AppKit
import SwiftUI

/// A themed replacement for a pop-up button, for choices with too many options for a
/// `SegmentedControl`. The trigger is a quiet field showing the current choice; the list opens in a
/// borderless child panel drawn with the design tokens instead of the system menu's accent highlight.
///
/// Keyboard: the trigger opens with Space (Full Keyboard Access) or a click; in the list the arrow
/// keys move, Return chooses and Escape closes. VoiceOver reads the trigger as the setting's name
/// with the current choice as its value, and each option as a button that is selected or not.
package struct SelectMenu<Value: Hashable>: View {
    package struct Option: Identifiable {
        package let id: Value
        package let title: String
        package let detail: String?

        package init(_ title: String, value: Value, detail: String? = nil) {
            self.id = value
            self.title = title
            self.detail = detail
        }
    }

    package struct Section: Identifiable {
        package let id: Int
        package let title: String?
        package let options: [Option]

        package init(_ title: String? = nil, id: Int = 0, options: [Option]) {
            self.id = id
            self.title = title
            self.options = options
        }
    }

    let title: String
    let sections: [Section]
    let placeholder: String?
    let triggerTitle: String?
    @Binding var selection: Value
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPresented = false
    @FocusState private var triggerFocused: Bool

    package init(
        _ title: String, selection: Binding<Value>, options: [Option], placeholder: String? = nil,
        triggerTitle: String? = nil
    ) {
        self.init(
            title, selection: selection, sections: [Section(options: options)],
            placeholder: placeholder, triggerTitle: triggerTitle)
    }

    package init(
        _ title: String, selection: Binding<Value>, sections: [Section], placeholder: String? = nil,
        triggerTitle: String? = nil
    ) {
        self.title = title
        self.sections = sections
        self.placeholder = placeholder
        self.triggerTitle = triggerTitle
        self._selection = selection
    }

    private var selectedTitle: String {
        triggerTitle ?? SelectMenuLogic.selectedTitle(selection: selection, sections: sections, placeholder: placeholder)
    }

    package var body: some View {
        Button {
            guard isEnabled else { return }
            isPresented.toggle()
        } label: {
            SelectMenuHoverTrigger(
                text: selectedTitle, isOpen: isPresented && isEnabled,
                compact: controlSize == .small || controlSize == .mini)
        }
        .buttonStyle(.plain)
        .focused($triggerFocused)
        .onChange(of: isEnabled) { enabled in
            if !enabled { isPresented = false }
        }
        .background {
            SelectMenuPanelAnchor(
                isPresented: $isPresented, title: title, sections: sections, selection: selection,
                reduceMotion: reduceMotion,
                onChoose: { value in
                    if value != selection { selection = value }
                },
                onRequestDismiss: { isPresented = false },
                onDismiss: { triggerFocused = true })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel(title)
        .accessibilityValue(selectedTitle)
        .accessibilityHint(String(localized: "打开选项列表"))
    }
}

private struct SelectMenuHoverTrigger: View {
    let text: String
    let isOpen: Bool
    let compact: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        SelectMenuTrigger(
            text: text, isOpen: isOpen, isHovered: isHovered, compact: compact)
            .onHover { inside in
                guard isEnabled else { return }
                guard surfaceIsActive else {
                    clearHover()
                    return
                }
                withAnimation(
                    DesignTokens.Motion.animation(
                        for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)
                ) {
                    isHovered = inside
                }
            }
            .onChange(of: isEnabled) { enabled in
                if !enabled { clearHover() }
            }
            .onChange(of: surfaceIsActive) { active in
                if !active { clearHover() }
            }
    }

    private func clearHover() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isHovered = false
        }
    }
}

/// The closed control: a quiet native-style field with token-based hover and open states.
struct SelectMenuTrigger: View {
    let text: String
    let isOpen: Bool
    let isHovered: Bool
    let compact: Bool
    @Environment(\.isEnabled) private var isEnabled

    init(text: String, isOpen: Bool, isHovered: Bool, compact: Bool) {
        self.text = text
        self.isOpen = isOpen
        self.isHovered = isHovered
        self.compact = compact
    }

    static func liftsChevron(isHovered: Bool, isOpen: Bool, isEnabled: Bool) -> Bool {
        isEnabled && (isHovered || isOpen)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        HStack(spacing: DesignTokens.Spacing.x2) {
            Text(text)
                .font(.system(size: DesignTokens.TypeSize.body, weight: .regular))
                .foregroundStyle(
                    !isEnabled ? DesignTokens.Colors.textSecondary
                        : (text == "—"
                            ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(
                    Self.liftsChevron(isHovered: isHovered, isOpen: isOpen, isEnabled: isEnabled)
                        ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .frame(height: SelectionControlMetrics.height(compact: compact))
        .background {
            shape
                .fill(DesignTokens.Colors.hoverFill)
                .overlay {
                    shape.fill(DesignTokens.Colors.hoverFill).opacity(isEnabled && isHovered ? 1 : 0)
                }
        }
        .overlay {
            shape.strokeBorder(
                isEnabled && isOpen
                    ? DesignTokens.Colors.accentFill.opacity(0.7) : DesignTokens.Colors.hairline,
                lineWidth: 1)
        }
        .contentShape(shape)
    }
}

/// Pure selection and keyboard-navigation rules shared by the view and its tests.
package enum SelectMenuLogic {
    package static func selectedTitle<Value: Hashable>(
        selection: Value, sections: [SelectMenu<Value>.Section], placeholder: String?
    ) -> String {
        sections.lazy.flatMap(\.options).first { $0.id == selection }?.title ?? placeholder ?? "—"
    }

    package static func initialHighlight<Value: Hashable>(
        selection: Value, requested: Value?, sections: [SelectMenu<Value>.Section]
    ) -> Value? {
        if let requested, contains(requested, in: sections) { return requested }
        return contains(selection, in: sections) ? selection : nil
    }

    package static func movedHighlight<Value: Hashable>(
        from highlighted: Value?, step: Int, in sections: [SelectMenu<Value>.Section]
    ) -> Value? {
        guard step == -1 || step == 1 else { return nil }
        let count = sections.reduce(0) { $0 + $1.options.count }
        guard count > 0 else { return nil }

        var currentIndex: Int?
        if let highlighted {
            var offset = 0
            for section in sections {
                if let index = section.options.firstIndex(where: { $0.id == highlighted }) {
                    currentIndex = offset + index
                    break
                }
                offset += section.options.count
            }
        }

        let targetIndex = currentIndex.map { min(max($0 + step, 0), count - 1) }
            ?? (step > 0 ? 0 : count - 1)
        var offset = targetIndex
        for section in sections {
            if offset < section.options.count { return section.options[offset].id }
            offset -= section.options.count
        }
        return nil
    }

    package static func selectionForReturn<Value: Hashable>(
        highlighted: Value?, in sections: [SelectMenu<Value>.Section]
    ) -> Value? {
        guard let highlighted, contains(highlighted, in: sections) else { return nil }
        return highlighted
    }

    @MainActor
    package static func idealWidth<Value: Hashable>(
        sections: [SelectMenu<Value>.Section]
    ) -> CGFloat {
        let bodyFont = NSFont.systemFont(ofSize: DesignTokens.TypeSize.body)
        let metadataFont = NSFont.systemFont(ofSize: DesignTokens.TypeSize.metadata, weight: .medium)
        var width: CGFloat = 220
        for section in sections {
            if let title = section.title {
                width = max(
                    width,
                    (title as NSString).size(withAttributes: [.font: metadataFont]).width + 26)
            }
            for option in section.options {
                width = max(
                    width,
                    (option.title as NSString).size(withAttributes: [.font: bodyFont]).width + 46)
                if let detail = option.detail {
                    width = max(
                        width,
                        (detail as NSString).size(withAttributes: [.font: metadataFont]).width + 46)
                }
            }
        }
        return width
    }

    package static func contentHeight<Value: Hashable>(
        sections: [SelectMenu<Value>.Section], maxHeight: CGFloat = 340
    ) -> CGFloat {
        var totalRowHeight: CGFloat = 0
        var headerCount = 0
        var optionCount = 0
        for section in sections where !section.options.isEmpty {
            if section.title != nil { headerCount += 1 }
            optionCount += section.options.count
            totalRowHeight += section.options.reduce(CGFloat.zero) {
                $0 + ($1.detail == nil ? 24 : 38)
            }
        }
        let itemCount = optionCount + headerCount
        let spacing = CGFloat(max(itemCount - 1, 0)) * 2
        let height = totalRowHeight + CGFloat(headerCount) * 20 + spacing + 10
        return min(max(height, 20), max(20, min(maxHeight, 340)))
    }

    private static func contains<Value: Hashable>(
        _ value: Value, in sections: [SelectMenu<Value>.Section]
    ) -> Bool {
        sections.contains { section in section.options.contains { $0.id == value } }
    }
}

package enum SelectMenuPanelPlacement {
    package static func frame(
        anchor: CGRect, visibleFrame: CGRect, width: CGFloat, idealHeight: CGFloat
    ) -> CGRect {
        let height = min(max(idealHeight, 20), 340)
        let gap: CGFloat = 4
        let belowHeight = anchor.minY - visibleFrame.minY - gap
        if belowHeight >= height {
            return CGRect(
                x: anchor.minX, y: anchor.minY - gap - height, width: width, height: height)
        }

        let aboveHeight = visibleFrame.maxY - anchor.maxY - gap
        return CGRect(
            x: anchor.minX, y: anchor.maxY + gap, width: width,
            height: min(height, max(20, aboveHeight)))
    }
}
 
/// The open list. Hover and the arrow keys move one highlight; the chosen option keeps a check mark.
package struct SelectMenuList<Value: Hashable>: View {
    let title: String
    let sections: [SelectMenu<Value>.Section]
    let selection: Value
    let width: CGFloat
    let heightLimit: CGFloat
    let initialHighlight: Value?
    let choose: (Value) -> Void
    let dismiss: () -> Void

    @State private var highlighted: Value?
    @FocusState private var focused: Bool

    package init(
        title: String, sections: [SelectMenu<Value>.Section], selection: Value, width: CGFloat,
        heightLimit: CGFloat = 340, initialHighlight: Value? = nil,
        choose: @escaping (Value) -> Void, dismiss: @escaping () -> Void
    ) {
        self.title = title
        self.sections = sections
        self.selection = selection
        self.width = width
        self.heightLimit = heightLimit
        self.initialHighlight = initialHighlight
        self.choose = choose
        self.dismiss = dismiss
        _highlighted = State(
            initialValue: SelectMenuLogic.initialHighlight(
                selection: selection, requested: initialHighlight, sections: sections))
    }

    static var rowHeight: CGFloat { 24 }
    static var detailRowHeight: CGFloat { 38 }
    static var headerHeight: CGFloat { 20 }
    static var maxHeight: CGFloat { 340 }

    var contentHeight: CGFloat {
        SelectMenuLogic.contentHeight(sections: sections, maxHeight: heightLimit)
    }

    package var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(sections) { section in
                        if !section.options.isEmpty {
                            if let header = section.title {
                                Text(header)
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .frame(height: Self.headerHeight, alignment: .bottomLeading)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(section.options) { option in
                                row(option).id(option.id)
                            }
                        }
                    }
                }
                .padding(5)
            }
            .frame(width: width, height: contentHeight)
            .focusable()
            .focused($focused)
            .selectMenuFocusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .up: move(-1, proxy: proxy)
                case .down: move(1, proxy: proxy)
                default: break
                }
            }
            .onExitCommand { dismiss() }
            .background {
                Button {
                    if let value = SelectMenuLogic.selectionForReturn(
                        highlighted: highlighted, in: sections)
                    {
                        choose(value)
                    }
                } label: {
                    EmptyView()
                }
                .keyboardShortcut(.defaultAction)
                .opacity(0)
                .accessibilityHidden(true)
            }
            .onAppear {
                let current = SelectMenuLogic.initialHighlight(
                    selection: selection, requested: initialHighlight, sections: sections)
                highlighted = current
                focused = true
                if let current { proxy.scrollTo(current, anchor: .center) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .background {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(DesignTokens.Colors.floatingSurface)
        }
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
        }
        .shadow(color: DesignTokens.Colors.floatingShadow, radius: 12, x: 0, y: 5)
    }

    private func row(_ option: SelectMenu<Value>.Option) -> some View {
        let selected = option.id == selection
        let active = option.id == highlighted
        return Button {
            choose(option.id)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.accentText)
                    .frame(width: 12)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.system(size: DesignTokens.TypeSize.body, weight: .regular))
                        .foregroundStyle(selected ? DesignTokens.Colors.accentText : DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let detail = option.detail {
                        Text(detail)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(
                height: option.detail == nil ? Self.rowHeight : Self.detailRowHeight,
                alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(DesignTokens.Colors.hoverFill)
                    .opacity(active ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { highlighted = option.id } }
        .accessibilityLabel(option.title)
        .accessibilityValue(option.detail ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func move(_ step: Int, proxy: ScrollViewProxy) {
        guard let next = SelectMenuLogic.movedHighlight(
            from: highlighted, step: step, in: sections)
        else { return }
        highlighted = next
        proxy.scrollTo(next)
    }
}
@MainActor
private final class SelectMenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
    }
}

@MainActor
private final class SelectMenuAnchorNSView: NSView {
    var onWindowChange: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?()
    }
}

private struct SelectMenuPanelAnchor<Value: Hashable>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let title: String
    let sections: [SelectMenu<Value>.Section]
    let selection: Value
    let reduceMotion: Bool
    let onChoose: (Value) -> Void
    let onRequestDismiss: () -> Void
    let onDismiss: () -> Void

    struct Configuration {
        let isPresented: Bool
        let title: String
        let sections: [SelectMenu<Value>.Section]
        let selection: Value
        let reduceMotion: Bool
        let onChoose: (Value) -> Void
        let onRequestDismiss: () -> Void
        let onDismiss: () -> Void
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SelectMenuAnchorNSView {
        let view = SelectMenuAnchorNSView()
        context.coordinator.attach(view)
        view.onWindowChange = { [weak coordinator = context.coordinator] in
            coordinator?.presentIfNeeded()
        }
        return view
    }

    func updateNSView(_ nsView: SelectMenuAnchorNSView, context: Context) {
        let coordinator = context.coordinator
        nsView.onWindowChange = { [weak coordinator] in coordinator?.presentIfNeeded() }
        coordinator.update(
            anchorView: nsView,
            configuration: Configuration(
                isPresented: isPresented, title: title, sections: sections, selection: selection,
                reduceMotion: reduceMotion, onChoose: onChoose,
                onRequestDismiss: onRequestDismiss, onDismiss: onDismiss))
    }

    static func dismantleNSView(_ nsView: SelectMenuAnchorNSView, coordinator: Coordinator) {
        nsView.onWindowChange = nil
        coordinator.dismantle()
    }

    @MainActor
    final class Coordinator {
        private weak var anchorView: SelectMenuAnchorNSView?
        private weak var parentWindow: NSWindow?
        private var surfaceFrame: CGRect = .zero
        private var panel: SelectMenuPanel?
        private var hostingView: NSHostingView<AnyView>?
        private var configuration: Configuration?
        private var requestedPresentation = false
        private var isClosing = false
        private var notifyAfterClose = false
        private var transitionGeneration = 0
        private var localMouseMonitor: Any?
        private var globalMouseMonitor: Any?
        private var windowObservers: [NSObjectProtocol] = []

        func attach(_ view: SelectMenuAnchorNSView) {
            anchorView = view
        }

        func update(anchorView: SelectMenuAnchorNSView, configuration: Configuration) {
            self.anchorView = anchorView
            self.configuration = configuration
            requestedPresentation = configuration.isPresented
            guard requestedPresentation else {
                closePanel(animated: !configuration.reduceMotion, notify: true)
                return
            }
            if isClosing { reopenPanel(reduceMotion: configuration.reduceMotion) }
            presentIfNeeded()
        }

        func presentIfNeeded() {
            guard
                requestedPresentation,
                let configuration,
                let anchorView,
                let parent = anchorView.window,
                let anchorFrame = Self.screenFrame(for: anchorView),
                !anchorFrame.isEmpty
            else { return }

            if let parentWindow, parentWindow !== parent {
                requestDismiss()
                return
            }
            guard
                let screen = parent.screen
                    ?? NSScreen.screens.first(where: { $0.frame.intersects(anchorFrame) })
                    ?? NSScreen.main
            else { return }

            let width = max(
                anchorFrame.width, SelectMenuLogic.idealWidth(sections: configuration.sections))
            let desiredHeight = SelectMenuLogic.contentHeight(sections: configuration.sections)
            let contentFrame = SelectMenuPanelPlacement.frame(
                anchor: anchorFrame, visibleFrame: screen.visibleFrame,
                width: width, idealHeight: desiredHeight)
            surfaceFrame = contentFrame
            let list = SelectMenuList(
                title: configuration.title, sections: configuration.sections,
                selection: configuration.selection, width: contentFrame.width,
                heightLimit: contentFrame.height,
                choose: { [weak self] value in
                    guard let self, let configuration = self.configuration else { return }
                    configuration.onChoose(value)
                    self.requestDismiss()
                },
                dismiss: { [weak self] in self?.requestDismiss() })
            let panelFrame = contentFrame.insetBy(dx: -12, dy: -12)
            let rootView = AnyView(
                list.padding(12)
                    .frame(width: panelFrame.width, height: panelFrame.height))

            if let panel, let hostingView {
                hostingView.rootView = rootView
                hostingView.frame = NSRect(origin: .zero, size: panelFrame.size)
                hostingView.autoresizingMask = [.width, .height]
                panel.appearance = parent.appearance
                panel.setFrame(panelFrame, display: true)
                if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
                return
            }

            let panel = SelectMenuPanel()
            panel.isFloatingPanel = true
            panel.appearance = parent.appearance
            panel.setFrame(panelFrame, display: false)
            panel.alphaValue = configuration.reduceMotion ? 1 : 0
            let hostingView = NSHostingView(rootView: rootView)
            hostingView.frame = NSRect(origin: .zero, size: panelFrame.size)
            hostingView.autoresizingMask = [.width, .height]
            panel.contentView = hostingView
            self.panel = panel
            self.hostingView = hostingView
            parentWindow = parent
            parent.addChildWindow(panel, ordered: .above)
            panel.makeKeyAndOrderFront(nil)
            installMouseMonitors()
            installWindowObservers(for: parent)

            if configuration.reduceMotion {
                panel.alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    panel.animator().alphaValue = 1
                }
            }
        }

        func dismantle() {
            requestedPresentation = false
            closePanel(animated: false, notify: false)
        }

        private func requestDismiss() {
            guard requestedPresentation, let configuration else { return }
            requestedPresentation = false
            closePanel(animated: !configuration.reduceMotion, notify: true)
            configuration.onRequestDismiss()
        }

        private func reopenPanel(reduceMotion: Bool) {
            guard let panel else { return }
            transitionGeneration += 1
            isClosing = false
            notifyAfterClose = false
            installMouseMonitors()
            if let parentWindow { installWindowObservers(for: parentWindow) }
            if reduceMotion {
                panel.alphaValue = 1
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    panel.animator().alphaValue = 1
                }
            }
        }

        private func closePanel(animated: Bool, notify: Bool) {
            guard let panel else { return }
            if isClosing {
                notifyAfterClose = notifyAfterClose || notify
                return
            }
            isClosing = true
            notifyAfterClose = notify
            transitionGeneration += 1
            let generation = transitionGeneration
            removeMonitors()
            removeWindowObservers()

            guard animated else {
                panel.alphaValue = 0
                finishClosing(panel, generation: generation)
                return
            }
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = 0.12
                    panel.animator().alphaValue = 0
                },
                completionHandler: { [weak self, weak panel] in
                    MainActor.assumeIsolated {
                        guard let self, let panel else { return }
                        self.finishClosing(panel, generation: generation)
                    }
                })
        }

        private func finishClosing(_ panel: SelectMenuPanel, generation: Int) {
            guard transitionGeneration == generation, self.panel === panel else { return }
            parentWindow?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.close()
            self.panel = nil
            hostingView = nil
            parentWindow = nil
            isClosing = false
            let notify = notifyAfterClose
            notifyAfterClose = false
            let onDismiss = configuration?.onDismiss
            configuration = nil
            if notify { onDismiss?() }
        }

        private func installMouseMonitors() {
            guard localMouseMonitor == nil else { return }
            let mouseDowns: NSEvent.EventTypeMask = [
                .leftMouseDown, .rightMouseDown, .otherMouseDown,
            ]
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDowns) {
                [weak self] event in
                MainActor.assumeIsolated { self?.handleLocalMouseDown(event) }
                return event
            }
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDowns) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.requestDismiss() }
            }
        }

        private func handleLocalMouseDown(_ event: NSEvent) {
            if let panel, event.window === panel {
                let point = panel.convertPoint(toScreen: event.locationInWindow)
                if !surfaceFrame.contains(point) { requestDismiss() }
                return
            }
            if let parentWindow, event.window === parentWindow, let anchorView,
                let anchorFrame = Self.screenFrame(for: anchorView)
            {
                let point = parentWindow.convertPoint(toScreen: event.locationInWindow)
                if anchorFrame.contains(point) { return }
            }
            requestDismiss()
        }

        private func installWindowObservers(for window: NSWindow) {
            guard windowObservers.isEmpty else { return }
            for name in [
                NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                NSWindow.willCloseNotification,
            ] {
                windowObservers.append(
                    NotificationCenter.default.addObserver(
                        forName: name, object: window, queue: .main
                    ) { [weak self] _ in
                        MainActor.assumeIsolated { self?.requestDismiss() }
                    })
            }
            windowObservers.append(
                NotificationCenter.default.addObserver(
                    forName: NSWindow.didResignKeyNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.panel?.isKeyWindow != true else { return }
                        self.requestDismiss()
                    }
                })
            if let panel {
                windowObservers.append(
                    NotificationCenter.default.addObserver(
                        forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
                    ) { [weak self, weak window] _ in
                        MainActor.assumeIsolated {
                            guard let self, window?.isKeyWindow != true else { return }
                            self.requestDismiss()
                        }
                    })
            }
        }

        private func removeMonitors() {
            if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
            if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
            localMouseMonitor = nil
            globalMouseMonitor = nil
        }

        private func removeWindowObservers() {
            for observer in windowObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            windowObservers.removeAll()
        }

        private static func screenFrame(for view: NSView) -> CGRect? {
            guard let window = view.window else { return nil }
            return window.convertToScreen(view.convert(view.bounds, to: nil))
        }
    }
}

extension View {
    /// The list draws its own highlight; the system focus ring would outline the whole panel.
    @ViewBuilder
    fileprivate func selectMenuFocusEffectDisabled() -> some View {
        if #available(macOS 14.0, *) {
            focusEffectDisabled()
        } else {
            self
        }
    }
}
