import Foundation

/// A UserDefaults suite for one test that never touches ~/Library/Preferences.
///
/// A plain suite name is stored as ~/Library/Preferences/<name>.plist, and cfprefsd writes an
/// empty plist back some time after `removePersistentDomain`, even when the file is deleted
/// straight away. An absolute suite name is stored at that path instead, so each suite lives in a
/// temporary directory: anything cfprefsd writes late, or a crashed test leaves behind, stays in
/// the system's temporary files.
package final class IsolatedDefaults: @unchecked Sendable {
    private static let directory: URL = {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HalcyonTestDefaults", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    /// An absolute path; pass it to `UserDefaults(suiteName:)` to reopen the same suite.
    package let suiteName: String
    package let defaults: UserDefaults

    private let lock = NSLock()
    private var isRemoved = false

    /// - Parameter prefix: a plain name such as `halcyon.tests.presets`, without a slash.
    package init(prefix: String) {
        precondition(
            !prefix.contains("/"), "IsolatedDefaults prefix must be a plain name: \(prefix)")
        suiteName = Self.directory.appendingPathComponent("\(prefix).\(UUID().uuidString)").path
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("Unable to create UserDefaults suite \(suiteName)")
        }
        self.defaults = defaults
    }

    package func remove() {
        lock.lock()
        defer { lock.unlock() }
        guard !isRemoved else { return }
        isRemoved = true
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(atPath: suiteName + ".plist")
    }

    deinit {
        remove()
    }
}
