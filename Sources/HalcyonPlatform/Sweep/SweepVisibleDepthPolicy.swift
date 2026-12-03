import Foundation

/// Adds bounded materialization below locations whose descendants are useful cleanup targets.
struct SweepVisibleDepthPolicy: Sendable {
    private let homeDirectory: String

    init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = Self.logicalPath(homeDirectory)
    }

    /// Number of additional directory levels beneath a matching prefix, including
    /// levels needed to reach a policy prefix when this path is one of its ancestors.
    func remainingDepth(at path: String) -> Int {
        let path = Self.logicalPath(path)
        var remaining = 0
        for rule in Self.rules(homeDirectory: homeDirectory) {
            if path == rule.prefix || path.hasPrefix(rule.prefix + "/") {
                let relativeDepth = path.dropFirst(rule.prefix.count).split(separator: "/").count
                remaining = max(remaining, rule.depth - relativeDepth)
                continue
            }

            let distanceToPrefix: Int
            if path == "/" {
                guard rule.prefix.hasPrefix("/") else { continue }
                distanceToPrefix = rule.prefix.dropFirst().split(separator: "/").count
            } else {
                guard rule.prefix.hasPrefix(path + "/") else { continue }
                distanceToPrefix = rule.prefix.dropFirst(path.count).split(separator: "/").count
            }
            remaining = max(remaining, distanceToPrefix + rule.depth)
        }
        return max(0, remaining)
    }

    private static func rules(homeDirectory: String) -> [(prefix: String, depth: Int)] {
        [
            (homeDirectory + "/Library/Caches", 2),
            (homeDirectory + "/Library/Logs", 1),
            (homeDirectory + "/Library/Developer", 3),
            (homeDirectory + "/Downloads", 1),
            (homeDirectory + "/.npm", 2),
            (homeDirectory + "/.cache", 2),
            (homeDirectory + "/.gradle", 2),
            (homeDirectory + "/.cargo", 2),
            (homeDirectory + "/go/pkg", 2),
            ("/Library/Caches", 1),
            ("/Library/Logs", 1),
        ]
    }

    private static func logicalPath(_ path: String) -> String {
        let dataPrefix = "/System/Volumes/Data"
        guard path == dataPrefix || path.hasPrefix(dataPrefix + "/") else { return path }
        let suffix = path.dropFirst(dataPrefix.count)
        return suffix.isEmpty ? "/" : String(suffix)
    }
}
