import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepCleanupAdvisorTests {
    private let home = URL(fileURLWithPath: "/Users/test", isDirectory: true)
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private let megabyte: Int64 = 1_024 * 1_024

    @Test func findsKnownCleanableCategoriesAndExcludesUnsafeLocations() {
        let scanTime = now
        let homeCaches = folder("/Users/test/Library/Caches", children: [
            folder("/Users/test/Library/Caches/ExampleApp", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/Homebrew", allocated: 60 * megabyte, children: [
                file("/Users/test/Library/Caches/Homebrew/download.tar", allocated: 5 * megabyte),
            ]),
            folder("/Users/test/Library/Caches/npm", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/pip", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/CocoaPods", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/Yarn", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/pnpm", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/Gradle", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/Cargo", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/Go", allocated: 60 * megabyte),
            folder("/Users/test/Library/Caches/Docker Desktop", allocated: 200 * megabyte, children: [
                folder("/Users/test/Library/Caches/Docker Desktop/x", allocated: 100 * megabyte, children: [
                    folder("/Users/test/Library/Caches/Docker Desktop/x/nested-docker-data", allocated: 100 * megabyte),
                ]),
            ]),
        ])
        let homeLogs = folder("/Users/test/Library/Logs", children: [
            folder("/Users/test/Library/Logs/ExampleApp", allocated: 60 * megabyte, children: [
                file("/Users/test/Library/Logs/ExampleApp/app.log", allocated: 60 * megabyte),
            ]),
        ])
        let derivedData = folder("/Users/test/Library/Developer/Xcode/DerivedData", allocated: 60 * megabyte)
        let archives = folder("/Users/test/Library/Developer/Xcode/Archives", allocated: 500 * megabyte)
        let deviceSupport = folder("/Users/test/Library/Developer/Xcode/iOS DeviceSupport", allocated: 60 * megabyte)
        let simulatorCaches = folder("/Users/test/Library/Developer/CoreSimulator/Caches", allocated: 60 * megabyte)
        let simulatorDevices = folder("/Users/test/Library/Developer/CoreSimulator/Devices", allocated: 500 * megabyte)
        let developer = folder("/Users/test/Library/Developer", children: [
            folder("/Users/test/Library/Developer/Xcode", children: [derivedData, archives, deviceSupport]),
            folder("/Users/test/Library/Developer/CoreSimulator", children: [simulatorCaches, simulatorDevices]),
        ])
        let library = folder("/Users/test/Library", children: [homeCaches, homeLogs, developer])

        let hiddenCache = folder("/Users/test/.cache", children: [
            folder("/Users/test/.cache/pip", allocated: 60 * megabyte),
            folder("/Users/test/.cache/yarn", allocated: 60 * megabyte),
            folder("/Users/test/.cache/pnpm", allocated: 60 * megabyte),
            folder("/Users/test/.cache/go-build", allocated: 60 * megabyte),
            folder("/Users/test/.cache/Foo", allocated: 60 * megabyte),
        ])
        let npm = folder("/Users/test/.npm", allocated: 60 * megabyte)
        let gradle = folder("/Users/test/.gradle", children: [
            folder("/Users/test/.gradle/caches", allocated: 60 * megabyte),
        ])
        let cargo = folder("/Users/test/.cargo", children: [
            folder("/Users/test/.cargo/registry", allocated: 60 * megabyte),
            folder("/Users/test/.cargo/git", allocated: 60 * megabyte),
            folder("/Users/test/.cargo/bin", allocated: 500 * megabyte),
        ])
        let go = folder("/Users/test/go", children: [
            folder("/Users/test/go/pkg", children: [
                folder("/Users/test/go/pkg/mod", allocated: 60 * megabyte),
            ]),
        ])
        let downloads = folder("/Users/test/Downloads", children: [
            folder("/Users/test/Downloads/archive", allocated: 1 * megabyte),
            file("/Users/test/Downloads/archive.zip", allocated: 60 * megabyte),
            folder("/Users/test/Downloads/source", allocated: 1 * megabyte),
            file("/Users/test/Downloads/source.tar.gz", allocated: 60 * megabyte),
            file("/Users/test/Downloads/old.dmg", allocated: 60 * megabyte),
        ])
        let user = folder("/Users/test", children: [library, hiddenCache, npm, gradle, cargo, go, downloads])

        let systemCaches = folder("/Library/Caches", children: [
            folder("/Library/Caches/SystemApp", allocated: 60 * megabyte),
        ])
        let systemLogs = folder("/Library/Logs", children: [
            file("/Library/Logs/system.log", allocated: 60 * megabyte),
        ])
        let systemLibrary = folder("/Library", children: [systemCaches, systemLogs])
        let root = folder("/", children: [folder("/Users", children: [user]), systemLibrary])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root,
            home: home,
            now: now,
            fileDates: { _ in scanTime.addingTimeInterval(-31 * 24 * 60 * 60) })

        #expect(Set(suggestions.map(\.category)) == Set(SweepCleanupSuggestion.Category.allCases))
        #expect(suggestions.allSatisfy { !$0.nodes.isEmpty && $0.expectedFreedBytes != nil })
        #expect(suggestions.first(where: { $0.category == .applicationCache })?.risk == .automaticallyRecreated)
        #expect(suggestions.first(where: { $0.category == .logs })?.risk == .confirmFirst)
        #expect(suggestions.first(where: { $0.category == .oldInstaller })?.risk == .confirmFirst)
        #expect(suggestions.first(where: { $0.category == .npmCache })?.risk == .redownloadOrRecompile)

        let homebrew = suggestions.first(where: { $0.category == .homebrewCache })
        #expect(homebrew?.urls == [URL(fileURLWithPath: "/Users/test/Library/Caches/Homebrew", isDirectory: true)])
        #expect(homebrew?.expectedFreedBytes == 60 * megabyte)

        let recommendedURLs = suggestions.flatMap(\.urls)
        #expect(Set(recommendedURLs).count == recommendedURLs.count)
        #expect(recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/.cache/pip", isDirectory: true)))
        #expect(!recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/.cache/Foo", isDirectory: true)))
        #expect(!recommendedURLs.contains(where: { $0.path.hasPrefix("/Users/test/Library/Caches/Docker Desktop") }))
        #expect(!recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/Library/Developer/Xcode/Archives", isDirectory: true)))
        #expect(!recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/Library/Developer/CoreSimulator/Devices", isDirectory: true)))
        #expect(!recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/.cargo/bin", isDirectory: true)))
    }

    @Test func doesNotRecommendUncleanableUnknownOrTooSmallNodes() {
        let caches = folder("/Users/test/Library/Caches", children: [
            folder("/Users/test/Library/Caches/Small", allocated: 49 * megabyte),
            folder(
                "/Users/test/Library/Caches/Protected", allocated: 100 * megabyte,
                safety: .protectedReadOnly, protectionReason: .runningApplication),
            folder("/Users/test/Library/Caches/Incomplete", allocated: 100 * megabyte, isComplete: false),
            folder("/Users/test/Library/Caches/Unknown", allocated: nil),
        ])
        let logs = folder("/Users/test/Library/Logs", children: [
            file("/Users/test/Library/Logs/Incomplete.log", allocated: 100 * megabyte, isComplete: false),
        ])
        let root = folder("/", children: [
            folder("/Users", children: [folder("/Users/test", children: [
                folder("/Users/test/Library", children: [caches, logs]),
            ])]),
        ])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now, fileDates: { _ in nil })

        #expect(suggestions.isEmpty)
    }

    @Test func matchesCachePathsBehindStartupVolumeFirmlink() {
        let pipPath = "/System/Volumes/Data/Users/test/.cache/pip"
        let firmlinkHome = URL(fileURLWithPath: "/System/Volumes/Data/Users/test", isDirectory: true)
        let root = folder(firmlinkHome.path, children: [
            folder(pipPath, allocated: 60 * megabyte),
        ])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: firmlinkHome, now: now, fileDates: { _ in nil })

        #expect(suggestions.map(\.category) == [.pipCache])
        #expect(suggestions[0].urls == [URL(fileURLWithPath: pipPath, isDirectory: true)])
    }

    @Test func returnsNoSuggestionsWhenCancelledDuringTraversal() {
        let downloads = folder("/Users/test/Downloads", children: [
            file("/Users/test/Downloads/old.dmg", allocated: 60 * megabyte),
        ])
        let root = folder("/", children: [downloads])
        var cancellationChecks = 0

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root,
            home: home,
            now: now,
            fileDates: { _ in nil },
            isCancelled: {
                cancellationChecks += 1
                return cancellationChecks >= 4
            })

        #expect(suggestions.isEmpty)
    }

    @Test func onlySuggestsOldInstallersPastThirtyDays() {
        let oldPath = "/Users/test/Downloads/old.dmg"
        let boundaryPath = "/Users/test/Downloads/boundary.pkg"
        let recentPath = "/Users/test/Downloads/recent.xip"
        let downloads = folder("/Users/test/Downloads", children: [
            file(oldPath, allocated: 60 * megabyte),
            package(boundaryPath, allocated: 60 * megabyte),
            file(recentPath, allocated: 60 * megabyte),
        ])
        let root = folder("/", children: [
            folder("/Users", children: [folder("/Users/test", children: [downloads])]),
        ])
        let dates = [
            oldPath: now.addingTimeInterval(-30 * 24 * 60 * 60 - 1),
            boundaryPath: now.addingTimeInterval(-30 * 24 * 60 * 60),
            recentPath: now.addingTimeInterval(-29 * 24 * 60 * 60),
        ]

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now, fileDates: { dates[$0.path] })

        #expect(suggestions.map(\.category) == [.oldInstaller])
        #expect(suggestions[0].urls == [URL(fileURLWithPath: oldPath)])
    }

    @Test func identifiesArchivesOnlyWhenAnExtensionlessSiblingFolderExists() {
        let extractedTgz = "/Users/test/Downloads/archive.tgz"
        let extracted7z = "/Users/test/Downloads/bundle.7z"
        let extractedZip = "/Users/test/Downloads/project.zip"
        let extractedTarball = "/Users/test/Downloads/source.tar.gz"
        let noFolder = "/Users/test/Downloads/standalone.tgz"
        let siblingIsFile = "/Users/test/Downloads/readme.7z"
        let downloads = folder("/Users/test/Downloads", children: [
            folder("/Users/test/Downloads/archive", allocated: 1 * megabyte),
            file(extractedTgz, allocated: 60 * megabyte),
            folder("/Users/test/Downloads/bundle", allocated: 1 * megabyte),
            file(extracted7z, allocated: 60 * megabyte),
            folder("/Users/test/Downloads/project", allocated: 1 * megabyte),
            file(extractedZip, allocated: 60 * megabyte),
            folder("/Users/test/Downloads/source", allocated: 1 * megabyte),
            file(extractedTarball, allocated: 60 * megabyte),
            file(noFolder, allocated: 60 * megabyte),
            file(siblingIsFile, allocated: 60 * megabyte),
            file("/Users/test/Downloads/readme", allocated: 1 * megabyte),
        ])
        let root = folder("/", children: [
            folder("/Users", children: [folder("/Users/test", children: [downloads])]),
        ])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now, fileDates: { _ in nil })
        let archiveSuggestion = suggestions.first(where: { $0.category == .extractedArchive })

        #expect(archiveSuggestion?.urls == [
            URL(fileURLWithPath: extractedTgz), URL(fileURLWithPath: extracted7z),
            URL(fileURLWithPath: extractedZip), URL(fileURLWithPath: extractedTarball),
        ])
        #expect(archiveSuggestion?.expectedFreedBytes == 240 * megabyte)
    }
}

private func folder(
    _ path: String,
    allocated: Int64? = 1,
    isComplete: Bool = true,
    safety: SweepSafety = .safe,
    protectionReason: SweepProtectionReason? = nil,
    children: [SweepNode] = []
) -> SweepNode {
    makeNode(
        path, kind: .folder, isDirectory: true, allocated: allocated, isComplete: isComplete,
        safety: safety, protectionReason: protectionReason, children: children)
}

private func file(_ path: String, allocated: Int64? = 1, isComplete: Bool = true) -> SweepNode {
    makeNode(path, kind: .file, isDirectory: false, allocated: allocated, isComplete: isComplete)
}

private func package(_ path: String, allocated: Int64? = 1) -> SweepNode {
    makeNode(path, kind: .package, isDirectory: true, allocated: allocated)
}

private func makeNode(
    _ path: String,
    kind: SweepNode.Kind,
    isDirectory: Bool,
    allocated: Int64?,
    isComplete: Bool = true,
    safety: SweepSafety = .safe,
    protectionReason: SweepProtectionReason? = nil,
    children: [SweepNode] = []
) -> SweepNode {
    let url = URL(fileURLWithPath: path, isDirectory: isDirectory)
    let usage = allocated.map { SweepUsage(allocated: $0, logical: $0) }
    return SweepNode(
        id: .item(url), name: url.lastPathComponent, kind: kind, usage: usage,
        isComplete: isComplete, children: children, category: .cache, safety: safety,
        protectionReason: protectionReason)
}
