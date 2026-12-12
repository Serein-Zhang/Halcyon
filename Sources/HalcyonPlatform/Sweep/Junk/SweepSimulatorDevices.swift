import Darwin
import Foundation

package struct SweepSimulatorDevices: Sendable {
    private let installedRuntimeIdentifiers: Set<String>?

    package init(installedRuntimeIdentifiers: Set<String>?) {
        self.installedRuntimeIdentifiers = installedRuntimeIdentifiers
    }

    package static func live() -> Self {
        Self(installedRuntimeIdentifiers: discoverInstalledRuntimeIdentifiers(
            at: URL(fileURLWithPath: "/", isDirectory: true)))
    }

    package func unavailableDeviceDescription(at deviceDirectory: URL) -> String? {
        guard let installedRuntimeIdentifiers,
              Self.isNonSymbolicLinkDirectory(at: deviceDirectory),
              let data = Self.readDevicePropertyList(
                at: deviceDirectory.appendingPathComponent("device.plist")),
              let propertyList = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let device = propertyList as? [String: Any],
              let runtime = device["runtime"] as? String,
              !runtime.isEmpty,
              let name = device["name"] as? String,
              !name.isEmpty,
              !installedRuntimeIdentifiers.contains(runtime) else {
            return nil
        }

        return "\(name) · \(Self.displayName(forRuntimeIdentifier: runtime))"
    }

    // Kept internal so tests can exercise the system path layout against a temporary root.
    static func discoverInstalledRuntimeIdentifiers(at root: URL) -> Set<String>? {
        let fileManager = FileManager.default
        var identifiers = Set<String>()

        let profileRuntimes = root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Developer", isDirectory: true)
            .appendingPathComponent("CoreSimulator", isDirectory: true)
            .appendingPathComponent("Profiles", isDirectory: true)
            .appendingPathComponent("Runtimes", isDirectory: true)
        guard let profileIdentifiers = runtimeIdentifiers(in: profileRuntimes, fileManager: fileManager) else {
            return nil
        }
        identifiers.formUnion(profileIdentifiers)

        let volumes = root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Developer", isDirectory: true)
            .appendingPathComponent("CoreSimulator", isDirectory: true)
            .appendingPathComponent("Volumes", isDirectory: true)
        guard let volumeDirectories = contentsOfDirectory(at: volumes, fileManager: fileManager) else {
            return nil
        }
        for volume in volumeDirectories {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: volume.path, isDirectory: &isDirectory) else { return nil }
            guard isDirectory.boolValue else { continue }
            guard contentsOfDirectory(at: volume, fileManager: fileManager) != nil else { return nil }

            let volumeRuntimes = volume
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Developer", isDirectory: true)
                .appendingPathComponent("CoreSimulator", isDirectory: true)
                .appendingPathComponent("Profiles", isDirectory: true)
                .appendingPathComponent("Runtimes", isDirectory: true)
            guard let volumeIdentifiers = runtimeIdentifiers(in: volumeRuntimes, fileManager: fileManager) else {
                return nil
            }
            identifiers.formUnion(volumeIdentifiers)
        }

        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        guard let applicationBundles = contentsOfDirectory(at: applications, fileManager: fileManager) else {
            return nil
        }

        var xcodeApplications = Set<URL>()
        for xcode in applicationBundles where isXcodeApplication(xcode) {
            xcodeApplications.insert(xcode)
        }

        let homePath = fileManager.homeDirectoryForCurrentUser.path
        guard let rootedHome = path(in: root, absolutePath: homePath) else { return nil }
        let homeApplications = rootedHome.appendingPathComponent("Applications", isDirectory: true)
        guard let homeApplicationBundles = contentsOfDirectory(at: homeApplications, fileManager: fileManager) else {
            return nil
        }
        for xcode in homeApplicationBundles where isXcodeApplication(xcode) {
            xcodeApplications.insert(xcode)
        }

        for entry in applicationBundles where entry.pathExtension != "app" {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: entry.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                continue
            }
            guard let nestedBundles = contentsOfDirectory(at: entry, fileManager: fileManager) else { return nil }
            for xcode in nestedBundles where isXcodeApplication(xcode) {
                xcodeApplications.insert(xcode)
            }
        }

        var scannedDeveloperDirectoryPaths = Set<String>()
        for xcode in xcodeApplications {
            let developerDirectory = xcode
                .appendingPathComponent("Contents", isDirectory: true)
                .appendingPathComponent("Developer", isDirectory: true)
            scannedDeveloperDirectoryPaths.insert(developerDirectory.standardizedFileURL.path)
            guard let xcodeIdentifiers = platformRuntimeIdentifiers(
                in: developerDirectory, fileManager: fileManager) else {
                return nil
            }
            identifiers.formUnion(xcodeIdentifiers)
        }

        let xcodeSelectLink = root.appendingPathComponent("var/db/xcode_select_link")
        var linkInfo = stat()
        let linkStatus = xcodeSelectLink.path.withCString { Darwin.lstat($0, &linkInfo) }
        if linkStatus == 0 {
            guard linkInfo.st_mode & S_IFMT == S_IFLNK,
                  let target = readSymbolicLink(at: xcodeSelectLink),
                  let developerDirectory = path(in: root, absolutePath: target) else {
                return nil
            }
            if !scannedDeveloperDirectoryPaths.contains(developerDirectory.standardizedFileURL.path) {
                guard let selectedIdentifiers = platformRuntimeIdentifiers(
                    in: developerDirectory, fileManager: fileManager) else {
                    return nil
                }
                identifiers.formUnion(selectedIdentifiers)
            }
        } else if errno != ENOENT {
            return nil
        }

        let imagesDirectory = root
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Developer", isDirectory: true)
            .appendingPathComponent("CoreSimulator", isDirectory: true)
            .appendingPathComponent("Images", isDirectory: true)
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: imagesDirectory.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue,
                  let imageIdentifiers = runtimeImageIdentifiers(
                    at: imagesDirectory.appendingPathComponent("images.plist"), fileManager: fileManager) else {
                return nil
            }
            identifiers.formUnion(imageIdentifiers)
        }

        return identifiers.isEmpty ? nil : identifiers
    }

    private static let maximumDevicePlistSize = 1_048_576

    private static func isNonSymbolicLinkDirectory(at url: URL) -> Bool {
        var info = stat()
        guard url.path.withCString({ Darwin.lstat($0, &info) }) == 0 else { return false }
        return info.st_mode & S_IFMT == S_IFDIR
    }

    private static func readDevicePropertyList(at url: URL) -> Data? {
        let descriptor = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }
        guard descriptor >= 0 else { return nil }
        defer { _ = Darwin.close(descriptor) }

        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 0,
              info.st_size <= off_t(maximumDevicePlistSize) else {
            return nil
        }

        var data = Data()
        data.reserveCapacity(Int(info.st_size))
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let remaining = maximumDevicePlistSize - data.count
            let requested = min(buffer.count, remaining + 1)
            var amountRead: Int
            repeat {
                amountRead = buffer.withUnsafeMutableBytes { bufferPointer in
                    Darwin.read(descriptor, bufferPointer.baseAddress, requested)
                }
            } while amountRead < 0 && errno == EINTR

            guard amountRead >= 0 else { return nil }
            if amountRead == 0 { return data }
            guard amountRead <= remaining else { return nil }
            buffer.withUnsafeBufferPointer { bufferPointer in
                data.append(contentsOf: UnsafeBufferPointer(
                    start: bufferPointer.baseAddress, count: amountRead))
            }
        }
    }

    private static func isXcodeApplication(_ url: URL) -> Bool {
        url.pathExtension == "app" && url.lastPathComponent.hasPrefix("Xcode")
    }

    private static func platformRuntimeIdentifiers(in developerDirectory: URL, fileManager: FileManager) -> Set<String>? {
        let platforms = developerDirectory.appendingPathComponent("Platforms", isDirectory: true)
        guard let platformBundles = contentsOfDirectory(at: platforms, fileManager: fileManager) else { return nil }

        var identifiers = Set<String>()
        for platform in platformBundles where platform.pathExtension == "platform" {
            let platformRuntimes = platform
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Developer", isDirectory: true)
                .appendingPathComponent("CoreSimulator", isDirectory: true)
                .appendingPathComponent("Profiles", isDirectory: true)
                .appendingPathComponent("Runtimes", isDirectory: true)
            guard let platformIdentifiers = runtimeIdentifiers(in: platformRuntimes, fileManager: fileManager) else {
                return nil
            }
            identifiers.formUnion(platformIdentifiers)
        }
        return identifiers
    }

    private static func path(in root: URL, absolutePath: String) -> URL? {
        guard absolutePath.hasPrefix("/") else { return nil }
        var path = root
        for component in absolutePath.split(separator: "/") {
            guard component != ".." else { return nil }
            if component != "." {
                path.appendPathComponent(String(component), isDirectory: true)
            }
        }
        return path
    }

    private static func readSymbolicLink(at url: URL) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let length = url.path.withCString { path in
            buffer.withUnsafeMutableBufferPointer { bufferPointer in
                Darwin.readlink(path, bufferPointer.baseAddress, bufferPointer.count)
            }
        }
        guard length >= 0, length < buffer.count,
              let target = String(bytes: buffer[..<length], encoding: .utf8),
              !target.isEmpty else {
            return nil
        }
        return target
    }

    // Kept internal so tests can exercise the system path layout against a temporary root.
    private static func contentsOfDirectory(at directory: URL, fileManager: FileManager) -> [URL]? {
        var info = stat()
        let status = directory.path.withCString { lstat($0, &info) }
        if status != 0 {
            guard errno == ENOENT || errno == ENOTDIR else { return nil }
            return []
        }
        guard info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [])
    }

    private static func runtimeIdentifiers(in directory: URL, fileManager: FileManager) -> Set<String>? {
        guard let bundles = contentsOfDirectory(at: directory, fileManager: fileManager) else { return nil }

        var identifiers = Set<String>()
        for bundle in bundles where bundle.pathExtension == "simruntime" {
            guard let identifier = runtimeIdentifier(at: bundle) else { return nil }
            identifiers.insert(identifier)
        }
        return identifiers
    }

    private static func runtimeIdentifier(at bundle: URL) -> String? {
        let infoPlist = bundle
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: infoPlist),
              let propertyList = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let info = propertyList as? [String: Any],
              let identifier = info["CFBundleIdentifier"] as? String,
              !identifier.isEmpty else {
            return nil
        }
        return identifier
    }

    private static func runtimeImageIdentifiers(at plistURL: URL, fileManager: FileManager) -> Set<String>? {
        guard let data = try? Data(contentsOf: plistURL),
              let propertyList = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let registry = propertyList as? [String: Any],
              let images = registry["images"],
              isPropertyListCollection(images) else {
            return nil
        }

        var identifiers = Set<String>()
        collectRuntimeIdentifiers(in: images, into: &identifiers)
        if let standaloneBundles = registry["standaloneBundles"] {
            guard isPropertyListCollection(standaloneBundles) else { return nil }
            collectRuntimeIdentifiers(in: standaloneBundles, into: &identifiers)
        }

        if !isEmptyPropertyListCollection(images) && identifiers.isEmpty {
            return nil
        }
        return identifiers
    }

    private static func isPropertyListCollection(_ value: Any) -> Bool {
        value is [Any] || value is [String: Any]
    }

    private static func isEmptyPropertyListCollection(_ value: Any) -> Bool {
        if let array = value as? [Any] { return array.isEmpty }
        if let dictionary = value as? [String: Any] { return dictionary.isEmpty }
        return false
    }

    private static func collectRuntimeIdentifiers(in value: Any, into identifiers: inout Set<String>) {
        if let string = value as? String {
            if string.hasPrefix("com.apple.CoreSimulator.SimRuntime."),
               string.count > "com.apple.CoreSimulator.SimRuntime.".count {
                identifiers.insert(string)
            }
        } else if let array = value as? [Any] {
            for element in array {
                collectRuntimeIdentifiers(in: element, into: &identifiers)
            }
        } else if let dictionary = value as? [String: Any] {
            for (key, nestedValue) in dictionary {
                if key.hasPrefix("com.apple.CoreSimulator.SimRuntime."),
                   key.count > "com.apple.CoreSimulator.SimRuntime.".count {
                    identifiers.insert(key)
                }
                collectRuntimeIdentifiers(in: nestedValue, into: &identifiers)
            }
        }
    }

    private static func displayName(forRuntimeIdentifier identifier: String) -> String {
        let prefix = "com.apple.CoreSimulator.SimRuntime."
        guard identifier.hasPrefix(prefix) else { return identifier }

        let suffix = identifier.dropFirst(prefix.count)
        let components = suffix.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let versionStart = components.firstIndex(where: { component in
            !component.isEmpty && component.allSatisfy(isASCIIDigit)
        }),
        versionStart > 0,
        components[versionStart...].allSatisfy({ component in
            !component.isEmpty && component.allSatisfy(isASCIIDigit)
        }) else {
            return identifier
        }

        let platform = components[..<versionStart].joined(separator: "-")
        guard !platform.isEmpty else { return identifier }
        let version = components[versionStart...].joined(separator: ".")
        return "\(platform) \(version)"
    }

    private static func isASCIIDigit(_ character: Character) -> Bool {
        character >= "0" && character <= "9"
    }
}
