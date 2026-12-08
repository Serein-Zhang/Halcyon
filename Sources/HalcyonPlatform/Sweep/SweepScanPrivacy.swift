import Foundation

struct SweepScanPrivacy: Sendable {
    let hasFullDiskAccess: Bool
    private let protectedDirectoryPrefixes: [[String]]

    static var live: Self {
        Self(
            home: FileManager.default.homeDirectoryForCurrentUser,
            hasFullDiskAccess: FullDiskAccessProbe.openError() == 0
        )
    }

    init(home: URL, hasFullDiskAccess: Bool) {
        self.hasFullDiskAccess = hasFullDiskAccess

        if home.isFileURL, let homeComponents = Self.standardizedComponents(home.path) {
            let libraryComponents = homeComponents + ["Library"]
            let containerRoots = ["Containers", "Group Containers", "Daemon Containers"].map {
                libraryComponents + [$0]
            }
            let browserDataPaths = [
                ["Application Support", "Microsoft Edge"],
                ["Application Support", "Google", "Chrome"],
                ["Application Support", "BraveSoftware", "Brave-Browser"],
            ].map { libraryComponents + $0 }
            let additionalProtectedPaths = [
                ["Caches", "com.apple.Safari"],
                ["Caches", "com.apple.SafariTechnologyPreview"],
                ["Application Support", "MobileSync"],
                ["WebKit", "com.apple.Safari"],
                ["HTTPStorages", "com.apple.Safari"],
            ].map { libraryComponents + $0 }
            self.protectedDirectoryPrefixes = containerRoots + browserDataPaths + additionalProtectedPaths
        } else {
            self.protectedDirectoryPrefixes = []
        }
    }

    func blocks(_ path: String) -> Bool {
        guard !hasFullDiskAccess,
              let components = Self.standardizedComponents(path) else {
            return false
        }

        return protectedDirectoryPrefixes.contains { prefix in
            components.count >= prefix.count
                && zip(components, prefix).allSatisfy { component, protectedComponent in
                    component.caseInsensitiveCompare(protectedComponent) == .orderedSame
                }
        }
    }

    func mayBlockDirectory(named name: UnsafePointer<CChar>) -> Bool {
        guard !hasFullDiskAccess else { return false }
        return Self.matchesASCIIName(name, "containers")
            || Self.matchesASCIIName(name, "group containers")
            || Self.matchesASCIIName(name, "daemon containers")
            || Self.matchesASCIIName(name, "chrome")
            || Self.matchesASCIIName(name, "microsoft edge")
            || Self.matchesASCIIName(name, "brave-browser")
            || Self.matchesASCIIName(name, "com.apple.safari")
            || Self.matchesASCIIName(name, "com.apple.safaritechnologypreview")
            || Self.matchesASCIIName(name, "mobilesync")
    }

    private static func standardizedComponents(_ path: String) -> [String]? {
        guard path.hasPrefix("/") else { return nil }

        let standardizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
        guard standardizedPath.hasPrefix("/") else { return nil }

        var components = standardizedPath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).precomposedStringWithCanonicalMapping }

        if components.count >= 5,
           components[0].caseInsensitiveCompare("System") == .orderedSame,
           components[1].caseInsensitiveCompare("Volumes") == .orderedSame,
           components[2].caseInsensitiveCompare("Data") == .orderedSame,
           components[3].caseInsensitiveCompare("Users") == .orderedSame {
            components.removeFirst(3)
        }

        return components
    }

    private static func matchesASCIIName(_ name: UnsafePointer<CChar>, _ expected: StaticString) -> Bool {
        let expectedBytes = expected.utf8Start
        let count = expected.utf8CodeUnitCount

        for index in 0..<count {
            var byte = UInt8(bitPattern: name[index])
            if byte >= 65 && byte <= 90 { byte += 32 }
            guard byte == expectedBytes[index] else { return false }
        }

        return name[count] == 0
    }
}
