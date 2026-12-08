import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepInstalledApplicationsTests {
    @Test func parsesValidIdentifiersAndRemovesSupportedSuffixes() {
        let applications = SweepInstalledApplications(bundleIdentifiers: ["net.unrelated.installed"])

        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "com.acme.editor", running: []) == "com.acme.editor")
        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "io.acme.tool_name-2", running: []) == "io.acme.tool_name-2")
        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "abcdef.vendor.app", running: []) == "abcdef.vendor.app")
        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "com.acme.editor.plist", running: []) == "com.acme.editor")
        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "com.acme.editor.savedState", running: []) == "com.acme.editor")
        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "com.acme.editor.binarycookies", running: []) == "com.acme.editor")
    }

    @Test func rejectsInvalidNamesAndProtectedPrefixes() {
        let applications = SweepInstalledApplications(bundleIdentifiers: ["net.unrelated.installed"])
        let invalidNames = [
            "x.acme.editor", "abcdefg.acme.editor", "Com.acme.editor", "com..editor",
            "com.acme", "com.acme.bad/name", "com.acme.bad+name", "com.acme.editor.",
        ]
        for name in invalidNames {
            #expect(applications.leftoverBundleIdentifier(forEntryNamed: name, running: []) == nil)
        }

        let protectedNames = [
            "com.apple.cache", "org.swift.swiftpm", "org.llvm.clang", "org.python.pip",
            "org.nodejs.npm", "com.serein.halcyon", "group.example.container",
        ]
        for name in protectedNames {
            #expect(applications.leftoverBundleIdentifier(forEntryNamed: name, running: []) == nil)
        }
        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "com.ApPlE.cache", running: []) == nil)
    }

    @Test func installedAndRunningApplicationsMatchByVendorPrefix() {
        let installed = SweepInstalledApplications(bundleIdentifiers: ["com.microsoft.Word"])
        #expect(installed.leftoverBundleIdentifier(
            forEntryNamed: "com.microsoft.office.licensing", running: []
        ) == nil)
        #expect(installed.leftoverBundleIdentifier(forEntryNamed: "com.other.editor", running: []) == "com.other.editor")

        let running = SweepInstalledApplications(bundleIdentifiers: ["net.unrelated.installed"])
        #expect(running.leftoverBundleIdentifier(
            forEntryNamed: "com.vendor.preferences", running: ["com.vendor.application"]
        ) == nil)
        #expect(running.leftoverBundleIdentifier(
            forEntryNamed: "com.vendor.preferences", running: ["COM.VENDOR.application"]
        ) == nil)
    }
    @Test func exactRegisteredBundleIdentifierIsNotReportedAsLeftover() {
        let applications = SweepInstalledApplications(
            bundleIdentifiers: ["net.unrelated.installed"],
            isRegistered: { $0 == "com.acme.editor" })
        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "com.acme.editor", running: []) == nil)
    }

    @Test func emptyInstalledSetNeverReportsLeftovers() {
        let applications = SweepInstalledApplications(bundleIdentifiers: [String]())
        #expect(applications.leftoverBundleIdentifier(forEntryNamed: "com.acme.editor", running: []) == nil)
    }

    @Test func enumeratesApplicationsAtRootsAndTwoFoldersBelow() throws {
        let fixture = try SweepInstalledApplicationsFixture()
        defer { fixture.remove() }

        try makeApplication(at: fixture.root, relativePath: "Direct.app", bundleIdentifier: "com.example.direct")
        try makeApplication(at: fixture.root, relativePath: "Folder/Nested.app", bundleIdentifier: "org.example.nested")
        try makeApplication(at: fixture.root, relativePath: "Folder/Deeper/TwoLevels.app", bundleIdentifier: "net.example.deep")
        try makeApplication(at: fixture.root, relativePath: "Internal.app", bundleIdentifier: "io.example.internal")
        try makeApplication(at: fixture.root, relativePath: "Internal.app/Contents/Resources/Hidden.app", bundleIdentifier: "io.example.hidden")

        let identifiers = try #require(SweepInstalledApplications.installedBundleIdentifiers(in: [fixture.root]))
        #expect(Set(identifiers) == [
            "com.example.direct", "org.example.nested", "net.example.deep", "io.example.internal",
        ])
    }
}

private struct SweepInstalledApplicationsFixture {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("halcyon-installed-apps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

private func makeApplication(at root: URL, relativePath: String, bundleIdentifier: String) throws {
    let contents = root
        .appendingPathComponent(relativePath, isDirectory: true)
        .appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let data = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": bundleIdentifier],
        format: .xml,
        options: 0
    )
    try data.write(to: contents.appendingPathComponent("Info.plist"))
}
