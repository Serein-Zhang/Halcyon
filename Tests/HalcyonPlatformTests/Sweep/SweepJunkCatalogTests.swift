import Foundation
import Testing
@testable import HalcyonPlatform

private let junkCatalogTestHome = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

@Test func junkCatalogRuleIDsAreUnique() {
    let ids = SweepJunkCatalog.rules.map(\.id)
    #expect(Set(ids).count == ids.count)
}

@Test func junkCatalogUsesEveryCategoryAndGroup() {
    let rules = SweepJunkCatalog.rules
    let categories = Set(rules.map(\.category))
    let groups = Set(rules.map(\.group))

    #expect(Set(SweepJunkCategory.allCases).isSubset(of: categories))
    #expect(Set(SweepJunkGroup.allCases).isSubset(of: groups))
}

@Test func junkCatalogRequiresFullDiskAccessForProtectedLocationsAndSafari() {
    let protectedTopLevelDirectories: Set<String> = [
        ".Trash", "Downloads", "Desktop", "Documents", "Movies",
    ]
    let protectedRules = SweepJunkCatalog.rules.filter { rule in
        let components = relativeRootComponents(for: rule)
        let isLibraryContainers = components.indices.contains { index in
            components[index] == "Library"
                && index + 1 < components.count
                && components[index + 1] == "Containers"
        }
        let isProtectedTopLevelDirectory = components.first.map(protectedTopLevelDirectories.contains) ?? false

        return isLibraryContainers
            || components.contains("MobileSync")
            || components.contains(".Trash")
            || isProtectedTopLevelDirectory
            || explicitlyTargetsSafari(rule.match)
    }

    #expect(!protectedRules.isEmpty)
    #expect(protectedRules.allSatisfy { $0.requiresFullDiskAccess })
}

@Test func junkCatalogPlacesSpecificMatchesBeforeChildrenAtTheSameRoot() {
    let rules = SweepJunkCatalog.rules

    for (childIndex, childRule) in rules.enumerated() where childRule.match == .children {
        let childRoot = childRule.root.url(home: junkCatalogTestHome)
        let specificMatchIndices = rules.enumerated().compactMap { index, rule -> Int? in
            guard rule.root.url(home: junkCatalogTestHome) == childRoot,
                  isNamedOrPrefixed(rule.match)
            else {
                return nil
            }
            return index
        }

        #expect(specificMatchIndices.allSatisfy { $0 < childIndex })
    }
}

@Test func junkCatalogCacheAndLogCatchAllRulesExcludeHalcyonData() {
    let cacheRoot = SweepJunkRoot.home(["Library", "Caches"]).url(home: junkCatalogTestHome)
    let logRoot = SweepJunkRoot.home(["Library", "Logs"]).url(home: junkCatalogTestHome)
    let catchAllRules = SweepJunkCatalog.rules.filter { rule in
        let root = rule.root.url(home: junkCatalogTestHome)
        return (root == cacheRoot || root == logRoot) && isCatchAllMatch(rule.match)
    }

    #expect(!catchAllRules.isEmpty)
    #expect(catchAllRules.allSatisfy { $0.excluding.contains("com.serein.halcyon*") })
}

@Test func junkCatalogRootsAvoidApplicationBundlesAndSystemDirectories() {
    let systemRoots: Set<String> = ["System", "usr", "bin", "sbin"]

    for rule in SweepJunkCatalog.rules {
        let components = rule.root.url(home: junkCatalogTestHome).pathComponents
        #expect(!components.contains(".app"))
        #expect(components.count < 2 || !systemRoots.contains(components[1]))
    }
}

@Test func junkCatalogSafeRulesAreLimitedToRebuildableGroups() {
    let safeGroups: Set<SweepJunkGroup> = [
        .applicationCaches, .userLogs, .diagnosticReports, .xcodeDerivedData,
        .xcodeCaches, .simulatorCaches, .browserCaches,
    ]

    #expect(SweepJunkCatalog.rules.filter { $0.risk == .safe }.allSatisfy { safeGroups.contains($0.group) })
}

@Test func junkCatalogHighImpactCategoriesRequireConfirmation() {
    let categories: Set<SweepJunkCategory> = [.largeOldFiles, .appLeftovers, .iosBackups]

    for category in categories {
        let categoryRules = SweepJunkCatalog.rules.filter { $0.category == category }
        #expect(!categoryRules.isEmpty)
        #expect(categoryRules.allSatisfy { $0.risk == .confirm })
    }

    let archiveRules = SweepJunkCatalog.rules.filter { $0.group == .xcodeArchives }
    #expect(!archiveRules.isEmpty)
    #expect(archiveRules.allSatisfy { $0.risk == .confirm })
}

@Test func junkCatalogTrashRulesAreReadOnlyAndCoverOnlyTheRoot() {
    let trashRules = SweepJunkCatalog.rules.filter { $0.category == .trash }

    #expect(!trashRules.isEmpty)
    #expect(trashRules.allSatisfy {
        $0.group == .trash && $0.disposition == .revealOnly && $0.match == .wholeRoot
    })
}

@Test func junkCatalogBrowserRulesStayWithinLibraryCaches() {
    let browserRules = SweepJunkCatalog.rules.filter { $0.group == .browserCaches }
    let browserCacheRoot = SweepJunkRoot.home(["Library", "Caches"])

    #expect(!browserRules.isEmpty)
    #expect(browserRules.allSatisfy {
        $0.category == .browserCaches && $0.root == browserCacheRoot
    })
}

@Test func junkRootURLsStandardizeHomeAndAbsolutePaths() {
    let homeRoot = SweepJunkRoot.home(["Library", "Caches", "..", "Logs"])
    let absoluteRoot = SweepJunkRoot.absolute("/Users/tester/Library/Caches/../Logs")
    let expectedPath = "/Users/tester/Library/Logs"

    #expect(homeRoot.url(home: junkCatalogTestHome).path == expectedPath)
    #expect(absoluteRoot.url(home: junkCatalogTestHome).path == expectedPath)
}

private func relativeRootComponents(for rule: SweepJunkRule) -> [String] {
    let components = rule.root.url(home: junkCatalogTestHome).pathComponents
    let homeComponents = junkCatalogTestHome.standardizedFileURL.pathComponents

    if components.starts(with: homeComponents) {
        return Array(components.dropFirst(homeComponents.count))
    }
    return Array(components.dropFirst())
}

private func explicitlyTargetsSafari(_ match: SweepJunkMatch) -> Bool {
    switch match {
    case .named(let names), .prefixed(let names):
        return names.contains("com.apple.Safari")
    default:
        return false
    }
}

private func isNamedOrPrefixed(_ match: SweepJunkMatch) -> Bool {
    switch match {
    case .named, .prefixed:
        return true
    default:
        return false
    }
}

private func isCatchAllMatch(_ match: SweepJunkMatch) -> Bool {
    switch match {
    case .children, .prefixed:
        return true
    default:
        return false
    }
}
