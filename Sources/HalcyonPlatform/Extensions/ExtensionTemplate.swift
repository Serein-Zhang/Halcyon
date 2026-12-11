import Darwin
import Foundation

package enum ExtensionTemplate {
    private static let stagedExtensionName = "extension"

    package static func copy(from template: URL, into root: URL, reservedIDs: Set<String>) throws -> URL {
        let templateID = try manifestIdentifier(at: template.appendingPathComponent("manifest.json"))
        let rootURL = root.standardizedFileURL
        let rootDescriptor = open(rootURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard rootDescriptor >= 0 else {
            throw posixError(errno)
        }
        defer { _ = close(rootDescriptor) }

        let staging = try makeStagingDirectory(rootDescriptor: rootDescriptor, rootURL: rootURL)
        defer {
            _ = close(staging.descriptor)
            try? FileManager.default.removeItem(at: staging.url)
        }

        let stagedExtensionURL = staging.url.appendingPathComponent(stagedExtensionName, isDirectory: true)
        try FileManager.default.copyItem(at: template, to: stagedExtensionURL)
        var stagedAttributes = stat()
        guard lstat(stagedExtensionURL.path, &stagedAttributes) == 0,
              (stagedAttributes.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: stagedExtensionURL.path])
        }

        var stagedID = templateID
        var suffix = 1
        while true {
            let candidateID: String
            if suffix == 1 {
                candidateID = templateID
            } else {
                candidateID = try suffixedIdentifier(templateID, suffix: suffix)
            }

            if !reservedIDs.contains(candidateID),
               try !pathExists(rootDescriptor: rootDescriptor, name: candidateID) {
                if stagedID != candidateID {
                    try setManifestIdentifier(candidateID, in: stagedExtensionURL.appendingPathComponent("manifest.json"))
                    stagedID = candidateID
                }
                if renameatx_np(staging.descriptor, stagedExtensionName, rootDescriptor, candidateID, UInt32(RENAME_EXCL)) == 0 {
                    return rootURL.appendingPathComponent(candidateID, isDirectory: true)
                }

                let errorCode = errno
                if errorCode != EEXIST {
                    throw posixError(errorCode)
                }
            }

            guard suffix < Int.max else {
                throw POSIXError(.EOVERFLOW)
            }
            suffix += 1
        }
    }

    private static func manifestIdentifier(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let value: Any
        do {
            value = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }

        guard let manifest = value as? [String: Any],
              let schema = manifest["schema"] as? Int,
              schema == 1,
              let identifier = manifest["id"] as? String,
              isValidIdentifier(identifier) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return identifier
    }

    private static func setManifestIdentifier(_ identifier: String, in url: URL) throws {
        var attributes = stat()
        guard lstat(url.path, &attributes) == 0,
              attributes.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }

        let data = try Data(contentsOf: url)
        let value: Any
        do {
            value = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }

        guard var manifest = value as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        manifest["id"] = identifier
        let replacement = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        // This is a private staging copy; leave the inode's metadata (including quarantine) intact.
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.write(contentsOf: replacement)
        try file.truncate(atOffset: UInt64(replacement.count))
    }

    private static func isValidIdentifier(_ identifier: String) -> Bool {
        let bytes = Array(identifier.utf8)
        guard bytes.count <= 100,
              let first = bytes.first,
              let last = bytes.last,
              isASCIIAlphanumeric(first),
              isASCIIAlphanumeric(last) else {
            return false
        }

        var previousWasSeparator = false
        for byte in bytes {
            if isASCIIAlphanumeric(byte) {
                previousWasSeparator = false
            } else if (byte == 45 || byte == 46), !previousWasSeparator {
                previousWasSeparator = true
            } else {
                return false
            }
        }
        return !previousWasSeparator
    }

    private static func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 122)
    }

    private static func suffixedIdentifier(_ identifier: String, suffix: Int) throws -> String {
        let suffixText = "-\(suffix)"
        let maximumPrefixLength = 100 - suffixText.utf8.count
        guard maximumPrefixLength > 0 else {
            throw POSIXError(.EOVERFLOW)
        }

        var prefix = Array(identifier.utf8.prefix(maximumPrefixLength))
        while let last = prefix.last, !isASCIIAlphanumeric(last) {
            prefix.removeLast()
        }
        guard !prefix.isEmpty else {
            throw POSIXError(.EOVERFLOW)
        }
        return String(decoding: prefix, as: UTF8.self) + suffixText
    }

    private static func makeStagingDirectory(rootDescriptor: Int32, rootURL: URL) throws -> (name: String, url: URL, descriptor: Int32) {
        for _ in 0..<8 {
            let name = ".halcyon-extension-staging-\(UUID().uuidString.lowercased())"
            guard mkdirat(rootDescriptor, name, mode_t(0o700)) == 0 else {
                let errorCode = errno
                if errorCode == EEXIST {
                    continue
                }
                throw posixError(errorCode)
            }

            let descriptor = openat(rootDescriptor, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else {
                let errorCode = errno
                _ = unlinkat(rootDescriptor, name, AT_REMOVEDIR)
                throw posixError(errorCode)
            }
            return (name, rootURL.appendingPathComponent(name, isDirectory: true), descriptor)
        }
        throw POSIXError(.EEXIST)
    }

    private static func pathExists(rootDescriptor: Int32, name: String) throws -> Bool {
        var attributes = stat()
        if fstatat(rootDescriptor, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0 {
            return true
        }

        let errorCode = errno
        if errorCode == ENOENT {
            return false
        }
        throw posixError(errorCode)
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
