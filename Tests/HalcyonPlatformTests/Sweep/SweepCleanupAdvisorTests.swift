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
            folder("/Users/test/Library/Caches/Google", allocated: 120 * megabyte, children: [
                folder("/Users/test/Library/Caches/Google/Chrome", allocated: 60 * megabyte),
            ]),
            folder("/Users/test/Library/Caches/com.google.Chrome", allocated: 60 * megabyte),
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
            file("/Users/test/Downloads/large-old.bin", allocated: 500 * megabyte),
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
            fileDates: { url in
                let ageInDays = url.lastPathComponent == "large-old.bin" ? 91 : 31
                return scanTime.addingTimeInterval(-TimeInterval(ageInDays) * 24 * 60 * 60)
            },
            isDataless: { _ in false },
            candidateSafetyOverride: { _ in true })

        #expect(Set(suggestions.map(\.category)) == Set(SweepCleanupSuggestion.Category.allCases))
        #expect(suggestions.allSatisfy { !$0.nodes.isEmpty && $0.expectedFreedBytes != nil })
        #expect(suggestions.first(where: { $0.category == .applicationCache })?.risk == .automaticallyRecreated)
        #expect(suggestions.first(where: { $0.category == .logs })?.risk == .confirmFirst)
        #expect(suggestions.first(where: { $0.category == .oldInstaller })?.risk == .confirmFirst)
        #expect(suggestions.first(where: { $0.category == .npmCache })?.risk == .redownloadOrRecompile)
        #expect(suggestions.first(where: { $0.category == .browserCache })?.risk == .automaticallyRecreated)
        #expect(suggestions.first(where: { $0.category == .largeOldDownload })?.risk == .confirmFirst)
        #expect(suggestions.first(where: { $0.category == .xcodeArchives })?.risk == .confirmFirst)

        let homebrew = suggestions.first(where: { $0.category == .homebrewCache })
        #expect(homebrew?.urls == [URL(fileURLWithPath: "/Users/test/Library/Caches/Homebrew", isDirectory: true)])
        #expect(homebrew?.expectedFreedBytes == 60 * megabyte)

        let recommendedURLs = suggestions.flatMap(\.urls)
        #expect(Set(recommendedURLs).count == recommendedURLs.count)
        #expect(recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/.cache/pip", isDirectory: true)))
        #expect(!recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/Library/Caches/Google", isDirectory: true)))
        #expect(recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/Library/Caches/Google/Chrome", isDirectory: true)))
        #expect(recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/Library/Caches/com.google.Chrome", isDirectory: true)))
        #expect(recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/Downloads/large-old.bin")))
        #expect(!recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/.cache/Foo", isDirectory: true)))
        #expect(!recommendedURLs.contains(where: { $0.path.hasPrefix("/Users/test/Library/Caches/Docker Desktop") }))
        #expect(recommendedURLs.contains(URL(fileURLWithPath: "/Users/test/Library/Developer/Xcode/Archives", isDirectory: true)))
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
            in: root, home: home, now: now, fileDates: { _ in nil }, isDataless: { _ in false },
            candidateSafetyOverride: { _ in true })

        #expect(suggestions.isEmpty)
    }

    @Test func matchesCachePathsBehindStartupVolumeFirmlink() {
        let pipPath = "/System/Volumes/Data/Users/test/.cache/pip"
        let firmlinkHome = URL(fileURLWithPath: "/System/Volumes/Data/Users/test", isDirectory: true)
        let root = folder(firmlinkHome.path, children: [
            folder(pipPath, allocated: 60 * megabyte),
        ])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: firmlinkHome, now: now, fileDates: { _ in nil },
            isDataless: { _ in false }, candidateSafetyOverride: { _ in true })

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
            isDataless: { _ in false },
            isCancelled: {
                cancellationChecks += 1
                return cancellationChecks >= 4
            },
            candidateSafetyOverride: { _ in true })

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
            in: root, home: home, now: now, fileDates: { dates[$0.path] },
            isDataless: { _ in false }, candidateSafetyOverride: { _ in true })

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
            in: root, home: home, now: now, fileDates: { _ in nil },
            isDataless: { _ in false }, candidateSafetyOverride: { _ in true })
        let archiveSuggestion = suggestions.first(where: { $0.category == .extractedArchive })

        #expect(archiveSuggestion?.urls == [
            URL(fileURLWithPath: extractedTgz), URL(fileURLWithPath: extracted7z),
            URL(fileURLWithPath: extractedZip), URL(fileURLWithPath: extractedTarball),
        ])
        #expect(archiveSuggestion?.expectedFreedBytes == 240 * megabyte)
    }
    @Test func recommendsOnlyRegularFilesAsArchivesAndInstallers() {
        let archivePath = "/Users/test/Downloads/bar.zip"
        let installerPath = "/Users/test/Downloads/setup.dmg"
        let downloads = folder("/Users/test/Downloads", children: [
            folder("/Users/test/Downloads/foo", allocated: 1 * megabyte),
            folder("/Users/test/Downloads/foo.zip", allocated: 60 * megabyte),
            folder("/Users/test/Downloads/bar", allocated: 1 * megabyte),
            file(archivePath, allocated: 60 * megabyte),
            folder("/Users/test/Downloads/setup.pkg", allocated: 60 * megabyte),
            package("/Users/test/Downloads/package-installer.pkg", allocated: 60 * megabyte),
            file(installerPath, allocated: 60 * megabyte),
        ])
        let root = folder("/", children: [
            folder("/Users", children: [folder("/Users/test", children: [downloads])]),
        ])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now,
            fileDates: { _ in now.addingTimeInterval(-31 * 24 * 60 * 60) },
            isDataless: { _ in false },
            candidateSafetyOverride: { _ in true })

        #expect(suggestions.first(where: { $0.category == .extractedArchive })?.urls == [
            URL(fileURLWithPath: archivePath),
        ])
        #expect(suggestions.first(where: { $0.category == .oldInstaller })?.urls == [
            URL(fileURLWithPath: installerPath),
        ])
    }

    @Test func doesNotRecommendDatalessDownloadPlaceholders() {
        let placeholderPath = "/Users/test/Downloads/cloud-installer.dmg"
        let downloads = folder("/Users/test/Downloads", children: [
            file(placeholderPath, allocated: 60 * megabyte),
        ])
        let root = folder("/", children: [
            folder("/Users", children: [folder("/Users/test", children: [downloads])]),
        ])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now,
            fileDates: { _ in now.addingTimeInterval(-31 * 24 * 60 * 60) },
            isDataless: { $0.path == placeholderPath },
            candidateSafetyOverride: { _ in true })

        #expect(suggestions.isEmpty)
    }

    @Test func doesNotRecommendPrivateLibraryData() {
        let downloadsPath = "/Users/test/Downloads"
        let ordinaryFolderPath = "\(downloadsPath)/old-files"
        let downloads = folder(downloadsPath, children: [
            folder(ordinaryFolderPath, allocated: 600 * megabyte),
        ])
        let caches = folder("/Users/test/Library/Caches", children: [
            folder("/Users/test/Library/Caches/RunningApp", allocated: 100 * megabyte,
                   safety: .protectedReadOnly, protectionReason: .runningApplication),
            folder("/Users/test/Library/Caches/ExampleApp", allocated: 60 * megabyte),
        ])
        let appSupportPath = "/Users/test/Library/Application Support"
        let addressBook = folder(
            "\(appSupportPath)/AddressBook", allocated: 600 * megabyte,
            safety: .resetsApplicationState)
        let containersRootPath = "/Users/test/Library/Containers"
        let containerBasePath = "\(containersRootPath)/com.example"
        let containerDataPath = "\(containerBasePath)/Data"
        let containerData = folder("\(containerDataPath)/Library", children: [
            folder("\(containerDataPath)/Library/Caches", allocated: 600 * megabyte),
            folder("\(containerDataPath)/Library/Application Support", allocated: 600 * megabyte),
        ])
        let containers = folder(containersRootPath, children: [
            folder(containerBasePath, children: [folder(containerDataPath, children: [
                containerData,
            ])]),
        ])
        let library = folder("/Users/test/Library", children: [
            caches,
            folder("/Users/test/Library/Mail", allocated: 600 * megabyte,
                   safety: .protectedReadOnly),
            folder(appSupportPath, children: [addressBook]),
            containers,
        ])
        let photos = folder("/Users/test/Pictures", children: [
            package("/Users/test/Pictures/Photos Library.photoslibrary", allocated: 600 * megabyte),
        ])
        let user = folder("/Users/test", children: [downloads, library, photos])
        let root = folder("/", children: [folder("/Users", children: [user])])
        let dates = [
            ordinaryFolderPath: now.addingTimeInterval(-91 * 24 * 60 * 60),
        ]

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now,
            fileDates: { dates[$0.path] },
            isDataless: { _ in false },
            candidateSafetyOverride: { _ in true })

        #expect(suggestions.flatMap(\.urls) == [
            URL(fileURLWithPath: "/Users/test/Library/Caches/ExampleApp", isDirectory: true),
            URL(fileURLWithPath: ordinaryFolderPath, isDirectory: true),
        ])
    }

    @Test func normalizesPhysicalDataVolumeRootBeforeCheckingCacheCandidates() {
        let dataRoot = "/System/Volumes/Data"
        let homePath = dataRoot + "/Users/Halcyon-SweepRoot-\(UUID().uuidString)"
        let cachePath = homePath + "/Library/Caches"
        let candidatePath = cachePath + "/ExampleApp"
        let caches = folder(cachePath, children: [folder(candidatePath, allocated: 60 * megabyte)])
        let library = folder(homePath + "/Library", children: [caches])
        let homeNode = folder(homePath, children: [library])
        let root = folder(dataRoot, children: [folder(dataRoot + "/Users", children: [homeNode])])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: URL(fileURLWithPath: homePath, isDirectory: true), now: now,
            fileDates: { _ in nil }, isDataless: { _ in false })

        #expect(suggestions.map(\.category) == [.applicationCache])
        #expect(suggestions.first?.urls == [URL(fileURLWithPath: candidatePath, isDirectory: true)])
    }


    @Test func doesNotRecommendAggregatedFoldersContainingDeepGitMarkers() throws {
        let rootURL = try makeCleanupTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let homeURL = rootURL.appendingPathComponent("home", isDirectory: true)
        let downloadsURL = homeURL.appendingPathComponent("Downloads", isDirectory: true)
        let candidateURL = downloadsURL.appendingPathComponent("old-project", isDirectory: true)
        let gitMarkerURL = candidateURL
            .appendingPathComponent("source/dependencies/repository/.git", isDirectory: true)
        try FileManager.default.createDirectory(
            at: gitMarkerURL, withIntermediateDirectories: true)

        let downloads = folder(downloadsURL.path, children: [
            folder(candidateURL.path, allocated: 600 * megabyte),
        ])
        let root = folder(rootURL.path, children: [
            folder(homeURL.path, children: [downloads]),
        ])
        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: homeURL, now: now,
            fileDates: { _ in now.addingTimeInterval(-91 * 24 * 60 * 60) },
            isDataless: { _ in false })

        #expect(suggestions.isEmpty)
    }

    @Test func doesNotRecommendCandidatesBelowHiddenGitMarkers() throws {
        let rootURL = try makeCleanupTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let homeURL = rootURL.appendingPathComponent("home", isDirectory: true)
        let downloadsURL = homeURL.appendingPathComponent("Downloads", isDirectory: true)
        let candidateURL = downloadsURL.appendingPathComponent("old-files", isDirectory: true)
        try FileManager.default.createDirectory(
            at: downloadsURL.appendingPathComponent(".git", isDirectory: true),
            withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: candidateURL, withIntermediateDirectories: true)

        let downloads = folder(downloadsURL.path, children: [
            folder(candidateURL.path, allocated: 600 * megabyte),
        ])
        let root = folder(rootURL.path, children: [
            folder(homeURL.path, children: [downloads]),
        ])
        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: homeURL, now: now,
            fileDates: { _ in now.addingTimeInterval(-91 * 24 * 60 * 60) },
            isDataless: { _ in false })

        #expect(suggestions.isEmpty)
    }

    @Test func doesNotRecommendFoldersContainingDatalessItems() throws {
        let rootURL = try makeCleanupTemporaryRoot()
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let homeURL = rootURL.appendingPathComponent("home", isDirectory: true)
        let downloadsURL = homeURL.appendingPathComponent("Downloads", isDirectory: true)
        let candidateURL = downloadsURL.appendingPathComponent("old-folder", isDirectory: true)
        let nestedFolderURL = candidateURL.appendingPathComponent("nested", isDirectory: true)
        let datalessURL = nestedFolderURL.appendingPathComponent("cloud-item.bin")
        try FileManager.default.createDirectory(
            at: nestedFolderURL, withIntermediateDirectories: true)
        try Data([0x01]).write(to: datalessURL)

        let downloads = folder(downloadsURL.path, children: [
            folder(candidateURL.path, allocated: 600 * megabyte),
        ])
        let root = folder(rootURL.path, children: [
            folder(homeURL.path, children: [downloads]),
        ])
        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: homeURL, now: now,
            fileDates: { _ in now.addingTimeInterval(-91 * 24 * 60 * 60) },
            isDataless: { $0 == datalessURL })

        #expect(suggestions.isEmpty)
    }

    @Test func matchesOnlyTheExactBrowserCacheLocationsWithoutOverlappingAncestors() {
        let cachesPath = "/Users/test/Library/Caches"
        let exactNames = [
            "Google/Chrome",
            "com.google.Chrome",
            "com.apple.Safari",
            "Firefox",
            "org.mozilla.firefox",
            "Microsoft Edge",
            "com.microsoft.edgemac",
            "BraveSoftware",
            "com.brave.Browser",
            "company.thebrowser.Browser",
        ]
        let directBrowserCaches = exactNames
            .filter { $0 != "Google/Chrome" }
            .map { folder("\(cachesPath)/\($0)", allocated: 60 * megabyte) }
        let google = folder("\(cachesPath)/Google", allocated: 120 * megabyte, children: [
            folder("\(cachesPath)/Google/Chrome", allocated: 60 * megabyte),
            folder("\(cachesPath)/Google/Chromium", allocated: 60 * megabyte),
        ])
        let caches = folder(cachesPath, children: [
            google,
            folder("\(cachesPath)/com.google.Chrome Canary", allocated: 60 * megabyte),
        ] + directBrowserCaches)
        let root = folder("/", children: [
            folder("/Users", children: [folder("/Users/test", children: [
                folder("/Users/test/Library", children: [caches]),
            ])]),
        ])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now, fileDates: { _ in nil },
            isDataless: { _ in false }, candidateSafetyOverride: { _ in true })
        let browserCache = suggestions.first(where: { $0.category == .browserCache })

        #expect(Set(browserCache?.urls.map(\.path) ?? []) == Set(exactNames.map { "\(cachesPath)/\($0)" }))
        #expect(browserCache?.urls.contains(URL(fileURLWithPath: "\(cachesPath)/Google/Chromium", isDirectory: true)) != true)
        #expect(browserCache?.urls.contains(URL(fileURLWithPath: "\(cachesPath)/com.google.Chrome Canary", isDirectory: true)) != true)
        #expect(browserCache?.urls.contains(URL(fileURLWithPath: "\(cachesPath)/Google", isDirectory: true)) != true)
    }

    @Test func suggestsLargeOldDownloadsOnlyPastBothThresholdsAndWithoutExistingClaims() {
        let downloadsPath = "/Users/test/Downloads"
        let largeFilePath = "\(downloadsPath)/large-old.bin"
        let largeFolderPath = "\(downloadsPath)/large-old-folder"
        let tooSmallPath = "\(downloadsPath)/under-500mb.bin"
        let recentPath = "\(downloadsPath)/89-days.bin"
        let boundaryPath = "\(downloadsPath)/exactly-90-days.bin"
        let installerPath = "\(downloadsPath)/old.dmg"
        let archivePath = "\(downloadsPath)/bundle.zip"
        let downloads = folder(downloadsPath, children: [
            file(largeFilePath, allocated: 500 * megabyte),
            folder(largeFolderPath, allocated: 500 * megabyte),
            file(tooSmallPath, allocated: 499 * megabyte),
            file(recentPath, allocated: 500 * megabyte),
            file(boundaryPath, allocated: 500 * megabyte),
            file(installerPath, allocated: 600 * megabyte),
            folder("\(downloadsPath)/bundle", allocated: 1 * megabyte),
            file(archivePath, allocated: 600 * megabyte),
        ])
        let root = folder("/", children: [
            folder("/Users", children: [folder("/Users/test", children: [downloads])]),
        ])
        let dates = [
            largeFilePath: now.addingTimeInterval(-91 * 24 * 60 * 60),
            largeFolderPath: now.addingTimeInterval(-91 * 24 * 60 * 60),
            tooSmallPath: now.addingTimeInterval(-120 * 24 * 60 * 60),
            recentPath: now.addingTimeInterval(-89 * 24 * 60 * 60),
            boundaryPath: now.addingTimeInterval(-90 * 24 * 60 * 60),
            installerPath: now.addingTimeInterval(-120 * 24 * 60 * 60),
            archivePath: now.addingTimeInterval(-120 * 24 * 60 * 60),
        ]

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now, fileDates: { dates[$0.path] },
            isDataless: { _ in false }, candidateSafetyOverride: { _ in true })
        let largeDownloads = suggestions.first(where: { $0.category == .largeOldDownload })

        #expect(Set(largeDownloads?.urls.map(\.path) ?? []) == Set([largeFilePath, largeFolderPath]))
        #expect(suggestions.first(where: { $0.category == .oldInstaller })?.urls == [
            URL(fileURLWithPath: installerPath),
        ])
        #expect(suggestions.first(where: { $0.category == .extractedArchive })?.urls == [
            URL(fileURLWithPath: archivePath),
        ])
    }

    @Test func recommendsOnlyTheExactXcodeArchivesPath() {
        let archivesPath = "/Users/test/Library/Developer/Xcode/Archives"
        let nearMatchPath = "/Users/test/Library/Developer/Xcode/Archives-old"
        let xcode = folder("/Users/test/Library/Developer/Xcode", children: [
            folder(archivesPath, allocated: 60 * megabyte),
            folder(nearMatchPath, allocated: 60 * megabyte),
        ])
        let root = folder("/", children: [
            folder("/Users", children: [folder("/Users/test", children: [
                folder("/Users/test/Library", children: [
                    folder("/Users/test/Library/Developer", children: [xcode]),
                ]),
            ])]),
        ])

        let suggestions = SweepCleanupAdvisor.suggestions(
            in: root, home: home, now: now, fileDates: { _ in nil },
            isDataless: { _ in false }, candidateSafetyOverride: { _ in true })
        let archives = suggestions.first(where: { $0.category == .xcodeArchives })

        #expect(archives?.urls == [URL(fileURLWithPath: archivesPath, isDirectory: true)])
        #expect(archives?.reason.contains("崩溃问题") == true)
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

private func makeCleanupTemporaryRoot() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
        "sweep-cleanup-advisor-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
        at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return root
}
