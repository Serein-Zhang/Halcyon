import CryptoKit
import Darwin
import Foundation

package struct ExtensionPaths: Sendable {
    package let supportDirectory: URL
    package var rootDirectory: URL { supportDirectory.appendingPathComponent("Extensions", isDirectory: true) }
    package var dataRootDirectory: URL { supportDirectory.appendingPathComponent("ExtensionData", isDirectory: true) }

    package init(supportDirectory: URL) { self.supportDirectory = supportDirectory }

    package static var standard: Self {
        Self(supportDirectory: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Halcyon", isDirectory: true))
    }

    package func prepareRoot() throws -> URL {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        return rootDirectory
    }

    // Only called with a validated manifest ID. A data-directory symlink must not hand an
    // extension another extension's data, or point creation outside the data root.
    package func prepareDataDirectory(for id: String) throws -> URL {
        let directory = dataRootDirectory.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        for location in [dataRootDirectory, directory] {
            let path = location.path
            let result = mkdir(path, mode_t(0o700))
            if result != 0, errno != EEXIST { throw ExtensionFiles.posixError(errno) }
            var info = stat()
            guard lstat(path, &info) == 0 else { throw ExtensionFiles.posixError(errno) }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw ExtensionFiles.posixError(ENOTDIR) }
        }
        return directory
    }
}

package enum ExtensionFiles {
    package static func hasDirectoryEntry(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 || errno != ENOENT
    }

    package static func manifestBytes(at url: URL) throws -> Data {
        let file = try openRegularFile(url)
        defer { try? file.close() }
        return try file.readToEnd() ?? Data()
    }

    package static func fingerprint(manifest: Data, executable: URL) throws -> String {
        let file = try openRegularFile(executable)
        defer { try? file.close() }
        var hash = SHA256()
        hash.update(data: manifest)
        withUnsafeBytes(of: UInt8(0)) { hash.update(bufferPointer: $0) }
        while let chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        let digits = Array("0123456789abcdef".utf8)
        var encoded: [UInt8] = []
        encoded.reserveCapacity(64)
        for byte in hash.finalize() {
            encoded.append(digits[Int(byte >> 4)])
            encoded.append(digits[Int(byte & 15)])
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    package static func isExecutable(_ url: URL) -> Bool {
        access(url.path, X_OK) == 0
    }

    package static func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
            || getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    private static func openRegularFile(_ url: URL) throws -> FileHandle {
        // Nonblocking makes the kind check safe even if the path was replaced with a FIFO.
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw posixError(errno) }
        var info = stat()
        if fstat(descriptor, &info) != 0 {
            let code = errno
            close(descriptor)
            throw posixError(code)
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            close(descriptor)
            throw posixError(EINVAL)
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    static func posixError(_ code: Int32) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
}
