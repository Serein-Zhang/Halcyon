import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonUI

@Suite(.serialized)
struct SweepBrowseSnapshotTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_BROWSE_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderBrowseSnapshots() async throws {
        try await SweepSnapshotRenderIsolation.withLock {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_SWEEP_BROWSE_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let fixture = try await Self.makeFixture()
        fixture.model.setSelected(true, node: fixture.downloads)
        #expect(fixture.model.selectedPaths.contains(fixture.downloads.url!))

        let appearances: [(name: String, appearance: NSAppearance.Name, colorScheme: ColorScheme)] = [
            ("light", .aqua, .light), ("dark", .darkAqua, .dark),
        ]
        for state in BrowseSnapshotState.allCases {
            if state == .applications {
                if let expansion = fixture.model.drill(into: fixture.applications, using: fixture.service) {
                    await expansion.value
                }
                #expect(fixture.model.currentNode?.id == fixture.applications.id)
                fixture.model.setSelected(true, node: fixture.featuredApplication)
                #expect(fixture.model.selectedPaths.contains(fixture.featuredApplication.url!))
            }

            for language in [SnapshotLanguage.chinese, .english] {
                try await language.rendering {
                    for appearance in appearances {
                        let languageName = language.rawValue == "en" ? "en" : "zh"
                        let filename = "\(state.rawValue)-\(languageName)-\(appearance.name).png"
                        try await Self.render(
                            state: state, model: fixture.model, root: fixture.result.root,
                            service: fixture.service, appearance: appearance.appearance,
                            colorScheme: appearance.colorScheme,
                            to: directory.appendingPathComponent(filename))
                    }
                }
            }
        }
        }
    }

    @MainActor
    private static func makeFixture() async throws -> SweepBrowseFixture {
        let dataPath = "/System/Volumes/Data"
        let homePath = "\(dataPath)/Users/serein-zhang"

        let libraryPath = "\(homePath)/Library"
        let caches = folder(
            "\(libraryPath)/Caches", name: "Caches",
            children: [
                file("\(libraryPath)/Caches/Browser Cache", name: "Browser Cache",
                     bytes: gb(340), category: .cache, safety: .safe),
                file("\(libraryPath)/Caches/Container Cache", name: "Container Cache",
                     bytes: gb(205), category: .cache, safety: .safe),
            ], category: .cache, safety: .safe)
        let applicationSupport = folder(
            "\(libraryPath)/Application Support", name: "Application Support",
            children: [
                file("\(libraryPath)/Application Support/Local Data", name: "Local Data",
                     bytes: gb(420), category: .applicationData, safety: .resetsApplicationState),
                file("\(libraryPath)/Application Support/Media", name: "Media",
                     bytes: gb(235), category: .applicationData, safety: .resetsApplicationState),
            ], category: .applicationData, safety: .resetsApplicationState)
        let libraryDeveloper = folder(
            "\(libraryPath)/Developer", name: "Developer",
            children: [
                file("\(libraryPath)/Developer/Simulator Runtimes", name: "Simulator Runtimes",
                     bytes: gb(118), category: .developerArtifact, safety: .safe),
            ], category: .developerArtifact, safety: .safe)
        let libraryUser = folder(
            libraryPath, name: "Library", children: [caches, applicationSupport, libraryDeveloper],
            safety: .protectedReadOnly)

        let developerPath = "\(homePath)/Developer"
        let developer = folder(
            developerPath, name: "Developer",
            children: [
                folder(
                    "\(developerPath)/Xcode", name: "Xcode",
                    children: [
                        file("\(developerPath)/Xcode/DerivedData", name: "DerivedData",
                             bytes: gb(315), category: .developerArtifact, safety: .safe),
                        file("\(developerPath)/Xcode/Archives", name: "Archives",
                             bytes: gb(142), category: .developerArtifact, safety: .safe),
                    ], category: .developerArtifact, safety: .safe),
                file("\(developerPath)/Build Cache", name: "Build Cache",
                     bytes: gb(96), category: .developerArtifact, safety: .safe),
            ], category: .developerArtifact, safety: .safe)

        let movies = folder(
            "\(homePath)/Movies", name: "Movies",
            children: [
                file("\(homePath)/Movies/Documentary ProRes.mov", name: "Documentary ProRes.mov",
                     bytes: gb(126), category: .largeFile, safety: .safe),
                file("\(homePath)/Movies/Screen Recordings", name: "Screen Recordings",
                     bytes: gb(36), category: .largeFile, safety: .safe),
            ], safety: .safe)
        let documents = folder(
            "\(homePath)/Documents", name: "Documents",
            children: [
                folder(
                    "\(homePath)/Documents/Projects", name: "Projects",
                    children: [
                        file("\(homePath)/Documents/Projects/Design Library.psd", name: "Design Library.psd",
                             bytes: gb(48), category: .largeFile, safety: .safe),
                        file("\(homePath)/Documents/Projects/Research Archive.zip", name: "Research Archive.zip",
                             bytes: gb(24), category: .largeFile, safety: .safe),
                    ], safety: .safe, isComplete: false),
                file("\(homePath)/Documents/Reference Library", name: "Reference Library",
                     bytes: gb(18), category: .other, safety: .safe),
            ], safety: .safe)
        let pictures = folder(
            "\(homePath)/Pictures", name: "Pictures",
            children: [
                package("\(homePath)/Pictures/Photos Library.photoslibrary", name: "Photos Library.photoslibrary",
                        bytes: gb(63), items: 38_200, category: .applicationData,
                        safety: .resetsApplicationState, trashOnly: true),
            ], safety: .safe)
        let downloads = folder(
            "\(homePath)/Downloads", name: "Downloads",
            children: [
                file("\(homePath)/Downloads/Final Cut Pro Trial.dmg", name: "Final Cut Pro Trial.dmg",
                     bytes: gb(31), category: .download, safety: .safe),
                file("\(homePath)/Downloads/Camera Originals.tar", name: "Camera Originals.tar",
                     bytes: gb(14), category: .largeFile, safety: .safe),
            ], safety: .safe)
        let music = folder(
            "\(homePath)/Music", name: "Music",
            children: [file("\(homePath)/Music/Library.musiclibrary", name: "Library.musiclibrary",
                            bytes: gb(16), category: .applicationData, safety: .resetsApplicationState)],
            safety: .safe)
        let desktop = folder(
            "\(homePath)/Desktop", name: "Desktop",
            children: [file("\(homePath)/Desktop/Delivery Folder", name: "Delivery Folder",
                            bytes: gb(3), category: .largeFile, safety: .safe)],
            safety: .safe)
        let publicFolder = folder(
            "\(homePath)/Public", name: "Public",
            children: [file("\(homePath)/Public/Shared Documents", name: "Shared Documents",
                            bytes: gb(1), category: .other, safety: .safe)],
            safety: .safe)
        let home = folder(
            homePath, name: "serein-zhang",
            children: [libraryUser, developer, movies, documents, pictures, downloads, music, desktop, publicFolder],
            safety: .protectedReadOnly)
        let otherUser = folder(
            "\(dataPath)/Users/Shared", name: "Shared",
            children: [file("\(dataPath)/Users/Shared/Exchange", name: "Exchange",
                            bytes: gb(8), category: .other, safety: .safe)],
            safety: .protectedReadOnly)
        let users = folder(
            "\(dataPath)/Users", name: "Users", children: [home, otherUser],
            safety: .protectedReadOnly)

        let applicationNames: [(String, Int64, Int)] = [
            ("Xcode.app", 118, 94_000),
            ("Autodesk Fusion.app", 96, 61_000),
            ("Adobe Photoshop 2026.app", 76, 47_500),
            ("Final Cut Pro.app", 48, 29_600),
            ("Microsoft PowerPoint.app", 36, 18_200),
            ("Logic Pro.app", 33, 22_800),
            ("Blender.app", 28, 17_100),
            ("Google Chrome.app", 24, 18_900),
            ("Slack.app", 19, 11_800),
            ("Visual Studio Code.app", 16, 12_700),
            ("Unity Hub.app", 14, 10_400),
            ("Steam.app", 12, 9_700),
            ("Docker.app", 10, 8_900),
            ("Microsoft Teams.app", 9, 7_400),
            ("OneDrive.app", 8, 6_200),
            ("Spotify.app", 7, 5_100),
            ("Mozilla Firefox.app", 6, 4_800),
            ("Notion.app", 5, 3_900),
            ("Zoom.app", 4, 3_200),
            ("Kindle.app", 3, 2_500),
            ("Safari Technology Preview.app", 2, 1_800),
            ("Evernote.app", 1, 1_200),
            ("Affinity Designer.app", 1, 900),
            ("Numbers.app", 1, 650),
            ("Keynote.app", 1, 500),
        ]
        let applicationPath = "\(dataPath)/Applications"
        let applications = applicationNames.map { entry -> SweepNode in
            let (name, size, items) = entry
            return package(
                "\(applicationPath)/\(name)", name: name, bytes: gb(size), items: items,
                category: .application, safety: .resetsApplicationState, trashOnly: true)
        }
        let applicationsAggregate = aggregate(
            parent: URL(fileURLWithPath: applicationPath, isDirectory: true),
            bytes: gb(154), directItemCount: 15, itemCount: 468_200, isComplete: false)
        let applicationsFolder = folder(
            applicationPath, name: "Applications",
            children: applications + [applicationsAggregate], category: .application,
            safety: .protectedReadOnly)

        let systemLibraryPath = "\(dataPath)/Library"
        let systemLibrary = folder(
            systemLibraryPath, name: "Library",
            children: [
                folder(
                    "\(systemLibraryPath)/Caches", name: "Caches",
                    children: [file("\(systemLibraryPath)/Caches/Shared Cache", name: "Shared Cache",
                                    bytes: gb(68), category: .cache, safety: .protectedReadOnly)],
                    category: .cache, safety: .protectedReadOnly),
                folder(
                    "\(systemLibraryPath)/Application Support", name: "Application Support",
                    children: [file("\(systemLibraryPath)/Application Support/Global Data", name: "Global Data",
                                    bytes: gb(47), category: .applicationData, safety: .protectedReadOnly)],
                    category: .applicationData, safety: .protectedReadOnly),
            ], safety: .protectedReadOnly)
        let opt = folder(
            "\(dataPath)/opt", name: "opt",
            children: [file("\(dataPath)/opt/homebrew", name: "homebrew",
                            bytes: gb(34), category: .developerArtifact, safety: .protectedReadOnly)],
            category: .developerArtifact, safety: .protectedReadOnly)
        let privateFolder = folder(
            "\(dataPath)/private", name: "private",
            children: [
                file("\(dataPath)/private/var", name: "var",
                     bytes: gb(27), category: .other, safety: .protectedReadOnly),
            ], safety: .protectedReadOnly)
        let usr = folder(
            "\(dataPath)/usr", name: "usr",
            children: [file("\(dataPath)/usr/local", name: "local",
                            bytes: gb(22), category: .developerArtifact, safety: .protectedReadOnly)],
            safety: .protectedReadOnly)

        let smallRootNames = [
            "Build Exports", "Recovered Projects", "Package Staging", "VM Templates",
            "Camera Uploads", "Archive Inbox", "Screen Captures", "Font Samples",
            "Localization Drafts", "Old Installers", "Device Backups", "Temporary Builds",
            "Shared Work", "Design Deliveries",
        ]
        let smallRootFolders = smallRootNames.enumerated().map { index, name in
            let path = "\(dataPath)/\(name)"
            return folder(
                path, name: name,
                children: [file(
                    "\(path)/Contents", name: "Contents",
                    bytes: gb(Int64(index % 4 + 1)) / 4,
                    category: index.isMultiple(of: 3) ? .download : .other, safety: .safe)],
                safety: .safe)
        }
        let rootURL = URL(fileURLWithPath: dataPath, isDirectory: true)
        let rootAggregate = aggregate(
            parent: rootURL, bytes: gb(26), directItemCount: 6, itemCount: 43_500)
        let root = folder(
            dataPath, name: "Data",
            children: [users, applicationsFolder, systemLibrary, opt, privateFolder, usr]
                + smallRootFolders + [rootAggregate],
            safety: .protectedReadOnly)
        let result = SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = root
        service.scanEvents = [.finished(result)]
        let model = SweepViewModel()
        await model.start(.folder(rootURL), service: service).value
        #expect(model.scanResult?.id == result.id)

        let featuredApplication = try #require(
            applications.first { $0.name == "Autodesk Fusion.app" })
        return SweepBrowseFixture(
            model: model, result: result, service: service, applications: applicationsFolder,
            downloads: downloads, featuredApplication: featuredApplication)
    }

    private static func file(
        _ path: String,
        name: String,
        bytes: Int64,
        category: SweepCategory,
        safety: SweepSafety
    ) -> SweepNode {
        SweepNode(
            id: .item(URL(fileURLWithPath: path)), name: name, kind: .file,
            usage: SweepUsage(allocated: bytes, logical: bytes), isComplete: true,
            itemCount: 1, children: [], owner: nil, category: category, safety: safety)
    }

    private static func package(
        _ path: String,
        name: String,
        bytes: Int64,
        items: Int,
        category: SweepCategory,
        safety: SweepSafety,
        trashOnly: Bool
    ) -> SweepNode {
        let ownerName = String(name.dropLast(4))
        return SweepNode(
            id: .item(URL(fileURLWithPath: path, isDirectory: true)), name: name, kind: .package,
            usage: SweepUsage(allocated: bytes, logical: bytes), isComplete: true,
            itemCount: items, children: [],
            owner: SweepOwner(identifier: ownerName.lowercased().replacingOccurrences(of: " ", with: "."),
                              name: ownerName),
            category: category, safety: safety, isTrashOnly: trashOnly)
    }

    private static func aggregate(
        parent: URL, bytes: Int64, directItemCount: Int, itemCount: Int, isComplete: Bool = true
    ) -> SweepNode {
        SweepNode(
            id: .aggregate(parent: parent), name: "", kind: .aggregate,
            usage: SweepUsage(allocated: bytes, logical: bytes), isComplete: isComplete,
            itemCount: itemCount, directItemCount: directItemCount, children: [], owner: nil,
            category: .other, safety: .protectedReadOnly)
    }

    private static func folder(
        _ path: String,
        name: String,
        children: [SweepNode],
        category: SweepCategory = .other,
        safety: SweepSafety = .safe,
        isComplete: Bool = true
    ) -> SweepNode {
        let allocated = children.reduce(Int64(0)) { $0 + ($1.usage?.allocated ?? 0) }
        let logical = children.reduce(Int64(0)) { $0 + ($1.usage?.logical ?? 0) }
        let itemCount = children.reduce(0) { $0 + $1.itemCount }
        return SweepNode(
            id: .item(URL(fileURLWithPath: path, isDirectory: true)), name: name, kind: .folder,
            usage: SweepUsage(allocated: allocated, logical: logical),
            isComplete: isComplete && children.allSatisfy(\.isComplete),
            itemCount: itemCount, children: children, owner: nil, category: category, safety: safety)
    }

    private static func gb(_ value: Int64) -> Int64 { value * 1_000_000_000 }

    @MainActor
    private static func render(
        state: BrowseSnapshotState,
        model: SweepViewModel,
        root: SweepNode,
        service: any SweepService,
        appearance: NSAppearance.Name,
        colorScheme: ColorScheme,
        to url: URL
    ) async throws {
        let width: CGFloat = 1_440
        let height: CGFloat = 960
        let rootView = ScrollView {
            SweepExplorer(model: model, root: root)
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .environment(\.colorScheme, colorScheme)
        .environment(\._colorSchemeContrast, .standard)
        .environment(\.sweepService, service)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(DesignTokens.Colors.canvas)
        .transaction { $0.animation = nil }
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        let target = NSSize(width: width, height: height)
        hosting.frame = NSRect(origin: .zero, size: target)

        let window = NSWindow(
            contentRect: NSRect(
                x: -width - 200, y: -height - 200, width: width, height: height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = try #require(NSAppearance(named: appearance))
        window.contentView = hosting
        window.setContentSize(target)
        hosting.frame = NSRect(origin: .zero, size: target)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            window.close()
        }

        // The map layout is prepared off the main actor; give it time to land before capturing.
        hosting.layoutSubtreeIfNeeded()
        for _ in 0..<24 {
            try await Task.sleep(for: .milliseconds(50))
            hosting.layoutSubtreeIfNeeded()
        }

        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(target.width * 2),
                pixelsHigh: Int(target.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = target
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

}

private enum BrowseSnapshotState: String, CaseIterable {
    case root = "browse-root"
    case applications = "browse-applications"
}

@MainActor
private struct SweepBrowseFixture {
    let model: SweepViewModel
    let result: SweepScanResult
    let service: FakeSweepService
    let applications: SweepNode
    let downloads: SweepNode
    let featuredApplication: SweepNode
}
