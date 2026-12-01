import AppKit

extension SidebarPage {
    /// The page a widget link opens: only `halcyon://page/<known page>`. A page whose module is
    /// turned off falls back to the overview. Anything else is ignored.
    static func widgetDestination(
        for url: URL, isVisible: (SidebarPage) -> Bool
    ) -> SidebarPage? {
        guard let name = WidgetLink.pageName(from: url), let page = SidebarPage(rawValue: name) else {
            return nil
        }
        return isVisible(page) ? page : .overview
    }
}

enum MainWindowDeepLink: Equatable {
    case currentPage
    case page(SidebarPage)

    init?(url: URL, isVisible: (SidebarPage) -> Bool) {
        if url.absoluteString.caseInsensitiveCompare("halcyon://") == .orderedSame {
            self = .currentPage
        } else if let page = SidebarPage.widgetDestination(for: url, isVisible: isVisible) {
            self = .page(page)
        } else {
            return nil
        }
    }
}

extension AppDelegate {
    /// Widget clicks only show the main window on a page; they never start an action.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let destination = urls.reversed().lazy.compactMap({
            MainWindowDeepLink(url: $0, isVisible: self.model.isVisible)
        }).first else { return }
        switch destination {
        case .currentPage: showMainWindow(nil)
        case .page(let page): showMainWindow(page)
        }
    }
}
