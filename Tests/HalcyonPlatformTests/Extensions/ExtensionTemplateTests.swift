import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Suite
struct ExtensionTemplateTests {
    @Test
    func reservedIdentifierIsUpdatedInFolderAndManifest() throws {
        let fixture = try ExtensionTemplateFixture()
        defer { try? FileManager.default.removeItem(at: fixture.workspace) }

        let result = try ExtensionTemplate.copy(from: fixture.template, into: fixture.root, reservedIDs: ["example"])

        #expect(result.lastPathComponent == "example-2")
        #expect(try manifestIdentifier(at: result) == "example-2")
    }

    @Test
    func occupiedFolderAndBrokenSymlinkAreNotOverwritten() throws {
        let fixture = try ExtensionTemplateFixture()
        defer { try? FileManager.default.removeItem(at: fixture.workspace) }

        let occupiedFolder = fixture.root.appendingPathComponent("example", isDirectory: true)
        try FileManager.default.createDirectory(at: occupiedFolder, withIntermediateDirectories: false)
        let brokenSymlink = fixture.root.appendingPathComponent("example-2", isDirectory: true)
        let missingTarget = fixture.workspace.appendingPathComponent("missing-target", isDirectory: true)
        try FileManager.default.createSymbolicLink(atPath: brokenSymlink.path, withDestinationPath: missingTarget.path)

        let result = try ExtensionTemplate.copy(from: fixture.template, into: fixture.root, reservedIDs: [])

        #expect(result.lastPathComponent == "example-3")
        #expect(FileManager.default.fileExists(atPath: occupiedFolder.path))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: brokenSymlink.path) == missingTarget.path)
        #expect(try manifestIdentifier(at: result) == "example-3")
    }

    @Test
    func copiedEntryRetainsExecutablePermission() throws {
        let fixture = try ExtensionTemplateFixture()
        defer { try? FileManager.default.removeItem(at: fixture.workspace) }

        let result = try ExtensionTemplate.copy(from: fixture.template, into: fixture.root, reservedIDs: [])
        let copiedEntry = result.appendingPathComponent("run.sh")
        let attributes = try FileManager.default.attributesOfItem(atPath: copiedEntry.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)

        #expect(permissions.intValue & 0o111 != 0)
    }

    private func manifestIdentifier(at directory: URL) throws -> String {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        let value = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL))
        let manifest = try #require(value as? [String: Any])
        return try #require(manifest["id"] as? String)
    }
}

private struct ExtensionTemplateFixture {
    let workspace: URL
    let template: URL
    let root: URL

    init() throws {
        let workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExtensionTemplateTests-\(UUID().uuidString)", isDirectory: true)
        self.workspace = workspace
        self.template = workspace.appendingPathComponent("template", isDirectory: true)
        self.root = workspace.appendingPathComponent("extensions", isDirectory: true)

        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: template, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)

        let manifest: [String: Any] = [
            "schema": 1,
            "id": "example",
            "name": "Example",
            "version": "1.0.0",
            "entry": "run.sh"
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        try manifestData.write(to: template.appendingPathComponent("manifest.json"))

        let entry = template.appendingPathComponent("run.sh")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: entry)
        guard chmod(entry.path, mode_t(0o755)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
