import AppKit
import Darwin
import Foundation

package struct SweepInstalledApplications: Sendable {
    private static let excludedVendorPrefixes: Set<String> = [
        "com.apple", "org.swift", "org.llvm", "org.python", "org.nodejs", "com.serein",
    ]
    private static let removableSuffixes = [".plist", ".savedState", ".binarycookies"]
    private static let directoryResourceKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]

    private let installedVendorPrefixes: Set<String>
    private let hasInstalledBundleIdentifiers: Bool
    private let isRegistered: @Sendable (String) -> Bool

    package init(
        bundleIdentifiers: some Sequence<String>,
        isRegistered: @escaping @Sendable (String) -> Bool = { _ in false }
    ) {
        var prefixes = Set<String>()
        var hasIdentifiers = false
        for identifier in bundleIdentifiers {
            hasIdentifiers = true
            if let prefix = Self.vendorPrefix(for: identifier) {
                prefixes.insert(prefix)
            }
        }
        installedVendorPrefixes = prefixes
        hasInstalledBundleIdentifiers = hasIdentifiers
        self.isRegistered = isRegistered
    }

    package static func live() -> Self {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Setapp", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
        ]
        guard let identifiers = installedBundleIdentifiers(in: roots) else {
            return Self(bundleIdentifiers: [String]())
        }
        return Self(bundleIdentifiers: identifiers, isRegistered: { Self.applicationIsRegistered($0) })
    }

    package func leftoverBundleIdentifier(forEntryNamed name: String, running: Set<String>) -> String? {
        guard hasInstalledBundleIdentifiers,
              let identifier = Self.parsedBundleIdentifier(fromEntryNamed: name),
              !isRegistered(identifier),
              let prefix = Self.vendorPrefix(for: identifier),
              !Self.excludedVendorPrefixes.contains(prefix),
              !installedVendorPrefixes.contains(prefix),
              !running.contains(where: { Self.vendorPrefix(for: $0) == prefix })
        else {
            return nil
        }
        return identifier
    }

    /// Enumerates direct `.app` entries and those up to two directory levels below each root.
    /// A nil result means enumeration was incomplete, so callers must not report leftovers.
    static func installedBundleIdentifiers(in roots: [URL]) -> [String]? {
        let fileManager = FileManager.default
        var identifiers: [String] = []

        for root in roots {
            guard let rootKind = entryKind(at: root) else {
                if !fileManager.fileExists(atPath: root.path) {
                    continue
                }
                return nil
            }
            guard !rootKind.isSymbolicLink, rootKind.isDirectory else { continue }
            guard appendApplications(
                in: root,
                remainingDirectoryLevels: 2,
                fileManager: fileManager,
                into: &identifiers) else {
                return nil
            }
        }
        return identifiers
    }

    private static func appendApplications(
        in directory: URL,
        remainingDirectoryLevels: Int,
        fileManager: FileManager,
        into identifiers: inout [String]
    ) -> Bool {
        guard let entries = directoryContents(at: directory, fileManager: fileManager) else { return false }

        for entry in entries {
            guard let kind = entryKind(at: entry) else { return false }
            guard !kind.isSymbolicLink else { continue }

            if isApplicationBundle(entry) {
                guard kind.isDirectory, let identifier = bundleIdentifier(at: entry) else { return false }
                identifiers.append(identifier)
            } else if kind.isDirectory && remainingDirectoryLevels > 0 {
                guard appendApplications(
                    in: entry,
                    remainingDirectoryLevels: remainingDirectoryLevels - 1,
                    fileManager: fileManager,
                    into: &identifiers) else {
                    return false
                }
            }
        }
        return true
    }

    private static func parsedBundleIdentifier(fromEntryNamed name: String) -> String? {
        let identifier: String
        if let suffix = removableSuffixes.first(where: { name.hasSuffix($0) }) {
            identifier = String(name.dropLast(suffix.count))
        } else {
            identifier = name
        }

        let components = identifier.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count >= 3,
              let first = components.first,
              (2...6).contains(first.utf8.count),
              first.utf8.allSatisfy({ (97...122).contains($0) }),
              components.allSatisfy(isValidIdentifierComponent),
              first != "group"
        else {
            return nil
        }
        return identifier
    }

    private static func isValidIdentifierComponent(_ component: Substring) -> Bool {
        !component.isEmpty && component.utf8.allSatisfy { byte in
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
                || byte == 45 || byte == 95
        }
    }

    private static func vendorPrefix(for identifier: String) -> String? {
        let components = identifier.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count >= 2, !components[0].isEmpty, !components[1].isEmpty else { return nil }
        return "\(components[0].lowercased()).\(components[1].lowercased())"
    }

    private static func entryKind(at url: URL) -> (isDirectory: Bool, isSymbolicLink: Bool)? {
        guard let values = try? url.resourceValues(forKeys: directoryResourceKeys),
              let isDirectory = values.isDirectory,
              let isSymbolicLink = values.isSymbolicLink
        else {
            return nil
        }
        return (isDirectory, isSymbolicLink)
    }

    private static func directoryContents(at url: URL, fileManager: FileManager) -> [URL]? {
        do {
            return try fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: Array(directoryResourceKeys),
                options: []
            )
        } catch {
            let cocoaError = error as NSError
            if (cocoaError.domain == NSCocoaErrorDomain && cocoaError.code == CocoaError.fileReadNoSuchFile.rawValue)
                || (cocoaError.domain == NSPOSIXErrorDomain && cocoaError.code == Int(ENOENT))
            {
                return []
            }
            return nil
        }
    }

    private static func isApplicationBundle(_ url: URL) -> Bool {
        url.pathExtension.caseInsensitiveCompare("app") == .orderedSame
    }

    private static func bundleIdentifier(at applicationURL: URL) -> String? {
        let infoURL = applicationURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let propertyList = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = propertyList as? [String: Any],
              let identifier = dictionary["CFBundleIdentifier"] as? String,
              !identifier.isEmpty
        else {
            return nil
        }
        return identifier
    }

    private static func applicationIsRegistered(_ identifier: String) -> Bool {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) != nil
            }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) != nil
            }
        }
    }
}
