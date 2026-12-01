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

extension AppDelegate {
    /// Widget clicks only show the main window on a page; they never start an action.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let page = urls.lazy.compactMap({ SidebarPage.widgetDestination(for: $0, isVisible: self.model.isVisible) }).last
        else { return }
        showMainWindow(page)
    }
}
