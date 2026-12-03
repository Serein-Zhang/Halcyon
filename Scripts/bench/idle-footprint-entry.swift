import AppKit
import Darwin
import HalcyonCore

// Compiled only into the isolated fixture (in place of HalcyonEntry.swift).
@main enum IdleFootprintEntry {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        let environment = ProcessInfo.processInfo.environment
        guard Bundle.main.bundleIdentifier == "com.serein.halcyon.idle-footprint",
            arguments.count == 3, ["menu", "window"].contains(arguments[1]),
            ["on", "off"].contains(arguments[2]),
            let dataPath = environment["HALCYON_IDLE_FIXTURE_DATA"],
            let homePath = environment["CFFIXED_USER_HOME"],
            dataPath == homePath + "/fixture"
        else { exit(EX_USAGE) }

        let data = URL(fileURLWithPath: dataPath, isDirectory: true)
        UserDefaults.standard.register(defaults: [SettingsKey.longHistoryEnabled: arguments[2] == "on"])
        let app = NSApplication.shared
        let delegate = AppDelegate(activateOnLaunch: false)
        app.delegate = delegate
        Task { @MainActor in
            for _ in 0..<50 {
                if let window = delegate.mainWindow, delegate.state.snapshot != nil {
                    // Mount the same product view without activating this copy over the user's app.
                    _ = delegate.mainWindowPresentation.show()
                    delegate.model.mainWindowIsOpen = true
                    window.orderFrontRegardless()
                    for _ in 0..<50 {
                        delegate.updateMainWindowVisibility()
                        if delegate.model.mainWindowVisible { break }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    guard delegate.model.mainWindowVisible else { exit(EX_UNAVAILABLE) }
                    if arguments[1] == "menu" {
                        delegate.hideToMenuBarFromMenu(nil)
                        guard !delegate.model.mainWindowIsOpen, !window.isVisible else { exit(EX_SOFTWARE) }
                    }
                    guard delegate.model.longHistoryEnabled == (arguments[2] == "on") else { exit(EX_CONFIG) }
                    do {
                        try Data("\(arguments[1]),\(arguments[2])\n".utf8)
                            .write(to: data.appendingPathComponent("ready"), options: .atomic)
                    } catch {
                        FileHandle.standardError.write(Data("\(error)\n".utf8))
                        exit(EX_IOERR)
                    }
                    return
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            exit(EX_TEMPFAIL)
        }
        withExtendedLifetime(delegate) { app.run() }
    }
}
