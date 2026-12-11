import CryptoKit
import Foundation
import Testing

@testable import HalcyonCore
import HalcyonPlatform

@Test func catalogIgnoresDirectoriesWithoutManifestAndRootFiles() throws {
    let fixture = try ExtensionCatalogFixture()
    defer { fixture.remove() }

    let manifestlessDirectory = fixture.rootDirectory.appendingPathComponent("notes", isDirectory: true)
    try FileManager.default.createDirectory(
        at: manifestlessDirectory, withIntermediateDirectories: true)
    try Data("not an extension".utf8).write(
        to: fixture.rootDirectory.appendingPathComponent("README.txt"))
    let validDirectory = try fixture.makeExtension(folderName: "example", id: "example")

    let candidates = try ExtensionCatalog.scan(paths: fixture.paths, locale: .english)

    #expect(candidates.count == 1)
    #expect(candidates.first?.source.path == validDirectory.path)
}

@Test func catalogFindsAnExtensionInASymlinkedDirectoryAndUsesItsResolvedPath() throws {
    let fixture = try ExtensionCatalogFixture()
    defer { fixture.remove() }

    let externalExtension = try fixture.makeExtension(
        folderName: "external-extension", id: "external", parentDirectory: fixture.supportDirectory)
    let link = fixture.rootDirectory.appendingPathComponent("linked-extension", isDirectory: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: externalExtension)

    let candidates = try ExtensionCatalog.scan(paths: fixture.paths, locale: .english)

    let candidate = try #require(candidates.first)
    #expect(candidates.count == 1)
    #expect(candidate.source.path == link.path)
    #expect(candidate.directory.path == externalExtension.resolvingSymlinksInPath().path)
    #expect(candidate.definition?.executable.path
        == externalExtension.appendingPathComponent("run.sh").resolvingSymlinksInPath().path)
}

@Test func catalogRejectsAnEntryWhoseResolvedPathEscapesTheExtensionDirectory() throws {
    let fixture = try ExtensionCatalogFixture()
    defer { fixture.remove() }

    let extensionDirectory = try fixture.makeExtension(folderName: "escaping", id: "escaping")
    let escapedEntry = fixture.container.appendingPathComponent("outside.sh")
    try Data("#!/bin/sh\n".utf8).write(to: escapedEntry)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: escapedEntry.path)
    let entryLink = extensionDirectory.appendingPathComponent("run.sh")
    try FileManager.default.removeItem(at: entryLink)
    try FileManager.default.createSymbolicLink(at: entryLink, withDestinationURL: escapedEntry)

    let candidates = try ExtensionCatalog.scan(paths: fixture.paths, locale: .english)

    let candidate = try #require(candidates.first)
    #expect(candidates.count == 1)
    #expect(candidate.issues.contains { $0.field == "entry" })
}

@Test func catalogRejectsANonExecutableEntry() throws {
    let fixture = try ExtensionCatalogFixture()
    defer { fixture.remove() }

    _ = try fixture.makeExtension(folderName: "not-executable", id: "not-executable", permissions: 0o644)

    let candidates = try ExtensionCatalog.scan(paths: fixture.paths, locale: .english)

    let candidate = try #require(candidates.first)
    #expect(candidates.count == 1)
    #expect(candidate.issues.contains { $0.field == "entry" })
}

@Test func catalogMarksBothExtensionsWithDuplicateIDsInvalid() throws {
    let fixture = try ExtensionCatalogFixture()
    defer { fixture.remove() }

    _ = try fixture.makeExtension(folderName: "first-copy", id: "shared-id")
    _ = try fixture.makeExtension(folderName: "second-copy", id: "shared-id")

    let candidates = try ExtensionCatalog.scan(paths: fixture.paths, locale: .english)

    #expect(candidates.count == 2)
    #expect(candidates.allSatisfy { candidate in
        candidate.issues.contains { $0.field == "id" }
    })
}

@Test func catalogFingerprintHashesExactManifestAndEntryBytesAndChangesWithEitherFile() throws {
    let fixture = try ExtensionCatalogFixture()
    defer { fixture.remove() }

    let manifest = Data(#"{"schema":1,"id":"fingerprint","name":"Example","version":"1.0","entry":"run.sh"}"#.utf8)
    let entry = Data("#!/bin/sh\nprintf 'one\\n'\n".utf8)
    let extensionDirectory = try fixture.makeExtension(
        folderName: "fingerprint", id: "fingerprint", manifestData: manifest, entryData: entry)
    let manifestURL = extensionDirectory.appendingPathComponent("manifest.json")
    let entryURL = extensionDirectory.appendingPathComponent("run.sh")

    let initial = try catalogFingerprint(in: fixture)
    var signedBytes = manifest
    signedBytes.append(0)
    signedBytes.append(entry)
    #expect(initial == sha256Hex(signedBytes))

    let changedManifest = Data(#"{"schema":1,"id":"fingerprint","name":"Changed","version":"1.0","entry":"run.sh"}"#.utf8)
    try changedManifest.write(to: manifestURL)
    let afterManifestChange = try catalogFingerprint(in: fixture)
    #expect(afterManifestChange != initial)

    let changedEntry = Data("#!/bin/sh\nprintf 'two\\n'\n".utf8)
    try changedEntry.write(to: entryURL)
    let afterEntryChange = try catalogFingerprint(in: fixture)
    #expect(afterEntryChange != afterManifestChange)
}

private struct ExtensionCatalogFixture {
    let container: URL
    let supportDirectory: URL
    let rootDirectory: URL

    var paths: ExtensionPaths {
        ExtensionPaths(supportDirectory: supportDirectory)
    }

    init() throws {
        container = FileManager.default.temporaryDirectory.appendingPathComponent(
            "HalcyonExtensionCatalogTests-\(UUID().uuidString)", isDirectory: true)
        supportDirectory = container.appendingPathComponent("support", isDirectory: true)
        rootDirectory = supportDirectory.appendingPathComponent("Extensions", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
    }

    func makeExtension(
        folderName: String,
        id: String,
        parentDirectory: URL? = nil,
        manifestData: Data? = nil,
        entryData: Data = Data("#!/bin/sh\n".utf8),
        permissions: Int = 0o755
    ) throws -> URL {
        let directory = (parentDirectory ?? rootDirectory).appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let entryURL = directory.appendingPathComponent("run.sh")
        try entryData.write(to: entryURL)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: entryURL.path)
        let manifest = manifestData ?? Data(
            "{\"schema\":1,\"id\":\"\(id)\",\"name\":\"Example\",\"version\":\"1.0\",\"entry\":\"run.sh\"}".utf8)
        try manifest.write(to: directory.appendingPathComponent("manifest.json"))
        return directory
    }

    func remove() {
        try? FileManager.default.removeItem(at: container)
    }
}

private func catalogFingerprint(in fixture: ExtensionCatalogFixture) throws -> String {
    let candidates = try ExtensionCatalog.scan(paths: fixture.paths, locale: .english)
    let candidate = try #require(candidates.first)
    let definition = try #require(candidate.definition)
    return definition.fingerprint
}

private func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}
