import Darwin
import Darwin.sys.vnode
import Foundation

package enum SweepDuplicateEligibility {
    private static let excludedAbsolutePathComponents: Set<String> = [
        "system", "usr", "bin", "sbin", "opt", "cores", "dev", "applications",
    ]
    private static let excludedRootDirectories: Set<String> = [
        "system", "private", "usr", "bin", "sbin", "opt", "cores", "dev", "volumes", "applications",
    ]

    /// 遍历时是否整棵跳过该目录（不进入）。
    package static func skipsDirectory(named name: String, path: String) -> Bool {
        guard let parts = components(of: path) else { return true }

        let lowercaseName = name.lowercased()
        if name.hasPrefix(".") || SweepClassification.isPackage(name)
            || SweepClassification.isProtectedName(name)
            || lowercaseName == "library" || lowercaseName == "node_modules" {
            return true
        }

        if parts.count == 1, let rootName = parts.first,
           excludedRootDirectories.contains(rootName.lowercased()) {
            return true
        }

        if SweepClassification.protectedPath(parts) {
            // 这些路径本身不可作为清理项，但必须穿过它们才能枚举到用户文件。
            if isUsersTraversalScaffold(parts) { return false }
            return true
        }
        return false
    }

    /// `root` 为已解析符号链接的扫描根路径，`path` 为根路径加相对路径。
    package static func isEligibleFile(path: String, within root: String) -> Bool {
        guard let normalizedPath = normalizedPath(path),
              let pathParts = components(of: normalizedPath),
              let rootParts = components(of: root),
              pathParts.count > rootParts.count,
              Array(pathParts.prefix(rootParts.count)) == rootParts,
              let filename = pathParts.last,
              !filename.hasPrefix("."),
              !SweepScanner.insidePackage(normalizedPath)
        else { return false }

        guard let firstPathComponent = pathParts.first,
              !excludedAbsolutePathComponents.contains(firstPathComponent.lowercased()) else {
            return false
        }

        for component in rootParts {
            let name = String(component)
            if name.hasPrefix(".") || SweepClassification.isPackage(name)
                || SweepClassification.isProtectedName(name)
                || name.lowercased() == "library" || name.lowercased() == "node_modules" {
                return false
            }
        }

        let relativeParts = Array(pathParts.dropFirst(rootParts.count))
        guard !SweepClassification.protectedPath(relativeParts) else { return false }

        var directoryPrefix: [Substring] = []
        directoryPrefix.reserveCapacity(relativeParts.count - 1)
        for component in relativeParts.dropLast() {
            directoryPrefix.append(component)
            let directoryPath = "/" + directoryPrefix.joined(separator: "/")
            if skipsDirectory(named: String(component), path: directoryPath) { return false }
        }
        return true
    }

    package static func isDataless(_ info: stat) -> Bool {
        UInt32(info.st_flags) & UInt32(SF_DATALESS) != 0
    }

    private static func components(of path: String) -> [Substring]? {
        guard let normalized = normalizedPath(path) else { return nil }
        return SweepClassification.components(normalized)
    }

    private static func normalizedPath(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }

    private static func isUsersTraversalScaffold(_ parts: [Substring]) -> Bool {
        guard let first = parts.first, first.caseInsensitiveCompare("Users") == .orderedSame else { return false }
        return parts.count <= 2
    }
}
