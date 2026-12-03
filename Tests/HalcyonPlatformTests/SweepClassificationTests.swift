import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepClassificationTests {
    @Test(arguments: [
        "/System/Library/Extensions",
        "/SYSTEM/Volumes/Data/usr/bin",
        "/private/var/db",
        "/Users/Alice/Library/Keychains",
        "/Users/Alice/Library/Messages",
        "/Users/Alice/Downloads/.TrAsHeS/item",
        "/usr/local/.SWeep-Cleanup-123",
        "/Volumes/Archive/private/var/db",
        "/Volumes/Archive/.Spotlight-V100",
        "/Volumes/Archive/usr/local/bin",
        "/Volumes/Archive/Applications/Example.app",
        "/Volumes/Archive/opt/homebrew/bin",
    ])
    func systemAndReservedPathsAreProtectedCaseInsensitively(_ path: String) {
        #expect(SweepClassification.protectedPath(SweepClassification.components(path)))
    }

    @Test func protectedNodesDoNotImplicitlyProtectOrdinaryDescendants() {
        #expect(SweepClassification.protectedPath(SweepClassification.components("/Users/Alice")))
        #expect(SweepClassification.protectedPath(SweepClassification.components("/Users/Alice/Library")))
        #expect(!SweepClassification.protectedPath(SweepClassification.components("/Users/Alice/Library/Caches")))
        #expect(!SweepClassification.protectedPath(SweepClassification.components("/Users/Alice/Downloads")))
        #expect(!SweepClassification.protectedPath(SweepClassification.components("/usr/local/Cellar")))
    }
    @Test func classificationPathsMatchCaseInsensitively() {
        let cache = classify("/users/alice/library/caches/com.google.chrome")
        #expect(cache.category == .cache)
        #expect(cache.safety == .safe)
        #expect(cache.owner?.name == "Google Chrome")
        #expect(classify("/users/alice/downloads/archive.zip").category == .download)
    }

    @Test func mountedVolumeRootIsProtectedButRecognizableUserDataRemainsClassifiable() {
        #expect(SweepClassification.protectedPath(SweepClassification.components("/Volumes")))
        #expect(SweepClassification.protectedPath(SweepClassification.components("/Volumes/Archive")))
        #expect(SweepClassification.protectedPath(
            SweepClassification.components("/Volumes/Archive/Applications/Example.app")))
        #expect(SweepClassification.protectedPath(
            SweepClassification.components("/Volumes/Archive/opt/homebrew/bin")))
        #expect(!SweepClassification.protectedPath(
            SweepClassification.components("/Volumes/Archive/Users/Alice/Downloads/report.zip")))

        let download = classify("/Volumes/Archive/Users/Alice/Downloads/report.zip")
        #expect(download.category == .download)
    }

    @Test func cachesLogsAndApplicationDataHaveConservativeSafetyAndNamedOwners() {
        let cache = classify("/Users/Alice/Library/Caches/com.google.Chrome/Default")
        #expect(cache.category == .cache)
        #expect(cache.safety == .safe)
        #expect(cache.owner == SweepOwner(identifier: "com.google.Chrome", name: "Google Chrome"))

        let log = classify("/Users/Alice/Library/Logs/com.apple.dt.Xcode/IDE.log")
        #expect(log.category == .log)
        #expect(log.safety == .safe)
        #expect(log.owner?.name == "Xcode")

        let data = classify("/Users/Alice/Library/Application Support/com.tinyspeck.slackmacgap")
        #expect(data.category == .applicationData)
        #expect(data.safety == .resetsApplicationState)
        #expect(data.owner == SweepOwner(identifier: "com.tinyspeck.slackmacgap", name: "Slack"))

        let state = classify("/Users/Alice/Library/Saved Application State/com.spotify.client.savedState")
        #expect(state.category == .applicationData)
        #expect(state.safety == .resetsApplicationState)
        #expect(state.owner == SweepOwner(identifier: "com.spotify.client", name: "Spotify"))
    }

    @Test func xcodeOnlyMarksRegenerableArtifactsSafeAndGroupContainersStayUnattributed() {
        let derivedData = classify("/Users/Alice/Library/Developer/Xcode/DerivedData/Project-123")
        #expect(derivedData.category == .developerArtifact)
        #expect(derivedData.safety == .safe)
        #expect(derivedData.owner?.name == "Xcode")

        let archive = classify("/Users/Alice/Library/Developer/Xcode/Archives/Release.xcarchive")
        #expect(archive.category == .developerArtifact)
        #expect(archive.safety == .resetsApplicationState)

        let xcodeState = classify("/Users/Alice/Library/Application Support/com.apple.dt.Xcode/Repositories")
        #expect(xcodeState.category == .applicationData)
        #expect(xcodeState.safety == .resetsApplicationState)

        let shared = classify("/Users/Alice/Library/Group Containers/TEAM123.com.tinyspeck.slackmacgap")
        #expect(shared.category == .applicationData)
        #expect(shared.safety == .resetsApplicationState)
        #expect(shared.owner == SweepOwner(
            identifier: "TEAM123.com.tinyspeck.slackmacgap", name: "TEAM123.com.tinyspeck.slackmacgap"))
    }

    @Test func downloadsLargeFilesAndApplicationPackagesKeepExpectedCategories() {
        let download = classify("/Users/Alice/Downloads/archive.zip")
        #expect(download.category == .download)
        #expect(download.safety == .resetsApplicationState)

        let largeFile = SweepClassification.classify(
            path: "/Users/Alice/Documents/archive.bin", kind: .file,
            usage: SweepUsage(allocated: 1, logical: 512 * 1_024 * 1_024))
        #expect(largeFile.category == .largeFile)
        #expect(largeFile.safety == .resetsApplicationState)

        let app = SweepClassification.classify(
            path: "/Applications/Example Editor.APP", kind: .package, usage: SweepUsage(allocated: 1, logical: 1))
        #expect(app.category == .application)
        #expect(app.safety == .resetsApplicationState)
        #expect(app.owner?.identifier == "/Applications/Example Editor.APP")
        #expect(app.owner?.name == "Example Editor")
        #expect(app.owner?.applicationURL == URL(fileURLWithPath: "/Applications/Example Editor.APP"))
    }

    @Test func packageManagerCachesAreClassifiedAsSafeRegenerableCaches() {
        let paths = [
            "/Users/Alice/.npm",
            "/Users/Alice/.cache/pip",
            "/Users/Alice/.cache/npm",
            "/Users/Alice/.cache/yarn",
            "/Users/Alice/.cache/pnpm",
            "/Users/Alice/.cache/go-build",
            "/Users/Alice/.gradle/caches/modules-2",
            "/Users/Alice/.cargo/registry/cache",
            "/Users/Alice/.cargo/git/checkouts",
            "/Users/Alice/go/pkg/mod/example.com",
            "/Users/Alice/Library/Caches/Homebrew",
            "/Users/Alice/Library/Caches/pip",
            "/Users/Alice/Library/Caches/CocoaPods",
            "/System/Volumes/Data/Users/Alice/.cache/go-build",
        ]
        for path in paths {
            let result = SweepClassification.classify(
                path: path, kind: .folder, usage: SweepUsage(allocated: 1, logical: 1))
            #expect(result.category == .cache)
            #expect(result.safety == .safe)
        }

        #expect(classify("/Users/Alice/.cargo/bin").category != .cache)
    }

    @Test func packageManagerCachesDoNotOverrideDockerHomebrewOrProjectOwnership() {
        let docker = classify("/Users/Alice/.docker/go/pkg/mod")
        #expect(docker.category == .applicationData)
        #expect(docker.safety != .safe)
        #expect(docker.owner?.identifier == "com.docker.docker")

        let homebrew = classify("/opt/homebrew/Cellar/x/.cargo/registry")
        #expect(homebrew.category == .developerArtifact)
        #expect(homebrew.safety != .safe)
        #expect(homebrew.owner?.identifier == "homebrew")

        let project = classify("/Users/Alice/Work/app/node_modules/.cache/npm")
        #expect(project.category != .cache || project.safety != .safe)
    }

    @Test @MainActor func applicationNamesAndRunningPathsUseInjectableSnapshots() {
        let snapshot: [URL?] = [
            URL(fileURLWithPath: "/Fixture/First.app"), nil, URL(fileURLWithPath: "/Fixture/Second.app"),
        ]
        #expect(SweepApplications.runningBundlePaths(snapshot: snapshot) == [
            "/Fixture/First.app", "/Fixture/Second.app",
        ])

        let unresolved = SweepOwner(identifier: "com.example.editor", name: "com.example.editor")
        let resolved = SweepApplications.resolve(unresolved) { identifier in
            #expect(identifier == "com.example.editor")
            return (url: URL(fileURLWithPath: "/Fixture/Example Editor.app"), name: "Example Editor")
        }
        #expect(resolved.identifier == "com.example.editor")
        #expect(resolved.name == "Example Editor")
        #expect(resolved.applicationURL == URL(fileURLWithPath: "/Fixture/Example Editor.app"))

        var lookupCalled = false
        let existingURL = URL(fileURLWithPath: "/Fixture/Already Resolved.app")
        let existing = SweepOwner(identifier: "com.example.existing", name: "Existing", applicationURL: existingURL)
        let unchanged = SweepApplications.resolve(existing) { _ in
            lookupCalled = true
            return nil
        }
        #expect(!lookupCalled)
        #expect(unchanged == existing)
    }
}

private func classify(_ path: String) -> SweepClassification {
    SweepClassification.classify(path: path, kind: .folder, usage: SweepUsage(allocated: 0, logical: 0))
}
@Test func packageExtensionsAreCaseInsensitive() {
    #expect(SweepClassification.isPackage("Example.APP"))
    #expect(SweepClassification.isPackage("Example.xcodeproj"))
    #expect(!SweepClassification.isPackage("Example.appx"))
}
