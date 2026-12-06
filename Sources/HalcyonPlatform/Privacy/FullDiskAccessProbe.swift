import Darwin
import Foundation

package enum FullDiskAccessProbe {
    private static let livePaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path,
            home.appendingPathComponent("Library/Safari/Bookmarks.plist").path,
        ]
    }()

    package static func openError(paths: [String]? = nil) -> Int32 {
        for path in paths ?? livePaths {
            let descriptor = open(path, O_RDONLY | O_CLOEXEC)
            if descriptor >= 0 {
                close(descriptor)
                return 0
            }

            let openError = errno
            if openError != ENOENT && openError != ENOTDIR { return openError }
        }
        return ENOENT
    }
}
