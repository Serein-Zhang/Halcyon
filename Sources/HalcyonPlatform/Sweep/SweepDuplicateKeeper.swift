import Foundation


package enum SweepDuplicateRecommendationReason: Equatable, Sendable {
    case copyName
    case betterLocation
    case uncertain
}

package enum SweepDuplicateKeeper {
    package static func ranked(_ files: [SweepDuplicateFile], home: URL) -> [SweepDuplicateFile] {
        let homePath = normalizedPath(home.standardizedFileURL.path)
        let names = Set(files.map { normalizedFileName(for: $0.url) })
        let rankedFiles = files.enumerated().map { index, file in
            let path = file.url.standardizedFileURL.path
            return RankedFile(
                file: file,
                index: index,
                locationScore: locationScore(for: normalizedPath(path), homePath: homePath),
                looksLikeCopy: looksLikeCopy(file.url, matchingNames: names),
                path: path,
                pathLength: path.utf8.count
            )
        }

        return rankedFiles.sorted(by: comesBefore).map(\.file)
    }

    /// 只在位置或明确副本命名能区分保留项时给出自动推荐；修改时间不足以判断原件。
    package static func recommendationReason(
        for rankedFiles: [SweepDuplicateFile], home: URL
    ) -> SweepDuplicateRecommendationReason {
        guard let recommended = rankedFiles.first else { return .uncertain }

        let homePath = normalizedPath(home.standardizedFileURL.path)
        let names = Set(rankedFiles.map { normalizedFileName(for: $0.url) })
        let recommendedPath = normalizedPath(recommended.url.standardizedFileURL.path)
        let recommendedLocation = locationScore(for: recommendedPath, homePath: homePath)
        let recommendedIsCopy = looksLikeCopy(recommended.url, matchingNames: names)
        var hasSameLocationPeer = false
        var hasLowerLocation = false
        var allSameLocationPeersAreCopies = !recommendedIsCopy

        for file in rankedFiles.dropFirst() {
            let path = normalizedPath(file.url.standardizedFileURL.path)
            let score = locationScore(for: path, homePath: homePath)
            guard score <= recommendedLocation else { return .uncertain }

            if score == recommendedLocation {
                hasSameLocationPeer = true
                if !looksLikeCopy(file.url, matchingNames: names) {
                    allSameLocationPeersAreCopies = false
                }
            } else {
                hasLowerLocation = true
            }
        }

        if hasLowerLocation, !hasSameLocationPeer { return .betterLocation }
        if hasSameLocationPeer, !recommendedIsCopy, allSameLocationPeersAreCopies {
            return .copyName
        }
        return .uncertain
    }

    private struct RankedFile {
        let file: SweepDuplicateFile
        let index: Int
        let locationScore: Int
        let looksLikeCopy: Bool
        let path: String
        let pathLength: Int
    }

    private static func comesBefore(_ lhs: RankedFile, _ rhs: RankedFile) -> Bool {
        if lhs.locationScore != rhs.locationScore { return lhs.locationScore > rhs.locationScore }
        if lhs.looksLikeCopy != rhs.looksLikeCopy { return !lhs.looksLikeCopy }
        if lhs.file.modified != rhs.file.modified { return lhs.file.modified < rhs.file.modified }
        if lhs.pathLength != rhs.pathLength { return lhs.pathLength < rhs.pathLength }
        if lhs.path != rhs.path { return lhs.path < rhs.path }
        return lhs.index < rhs.index
    }

    private static func locationScore(for path: String, homePath: String) -> Int {
        if path.split(separator: "/").contains(where: { $0 == "tmp" || $0 == "Temp" || $0 == "Caches" }) {
            return 0
        }

        if ["Downloads", "Desktop"].contains(where: {
            isWithin(path, directory: appendingComponent($0, to: homePath))
        }) {
            return 0
        }

        if ["Documents", "Pictures", "Movies", "Music"].contains(where: {
            isWithin(path, directory: appendingComponent($0, to: homePath))
        }) {
            return 2
        }

        return 1
    }

    private static func appendingComponent(_ component: String, to path: String) -> String {
        path == "/" ? "/" + component : path + "/" + component
    }

    private static func isWithin(_ path: String, directory: String) -> Bool {
        path == directory || path.hasPrefix(directory == "/" ? "/" : directory + "/")
    }

    private static func normalizedPath(_ path: String) -> String {
        let startupVolume = "/System/Volumes/Data"
        if path == startupVolume { return "/" }
        if path.hasPrefix(startupVolume + "/") {
            return String(path.dropFirst(startupVolume.count))
        }
        return path
    }

    private static func normalizedFileName(for url: URL) -> String {
        url.lastPathComponent.lowercased()
    }

    private static func normalizedNameStem(for url: URL) -> String {
        url.deletingPathExtension().lastPathComponent.lowercased()
    }

    private static func looksLikeCopy(_ url: URL, matchingNames names: Set<String>) -> Bool {
        let name = normalizedNameStem(for: url)
        if endsWithCopyMarker(name) { return true }
        guard let baseName = removingNumberedParentheticalSuffix(from: name)
            ?? removingTrailingSpaceNumber(from: name) else { return false }
        let pathExtension = url.pathExtension.lowercased()
        let baseFileName = pathExtension.isEmpty ? baseName : baseName + "." + pathExtension
        return names.contains(baseFileName)
    }

    private static func endsWithCopyMarker(_ name: String) -> Bool {
        let markers = [" copy", " 副本"]
        return markers.contains(where: { name.count > $0.count && name.hasSuffix($0) })
    }

    private static func removingNumberedParentheticalSuffix(from name: String) -> String? {
        guard name.last == ")", let openingParenthesis = name.lastIndex(of: "("),
              openingParenthesis > name.startIndex else { return nil }
        let digits = name[name.index(after: openingParenthesis)..<name.index(before: name.endIndex)]
        guard !digits.isEmpty && digits.allSatisfy(\.isNumber) else { return nil }
        var baseEnd = openingParenthesis
        while baseEnd > name.startIndex {
            let previous = name.index(before: baseEnd)
            guard name[previous] == " " else { break }
            baseEnd = previous
        }
        guard baseEnd > name.startIndex else { return nil }
        return String(name[..<baseEnd])
    }

    private static func removingTrailingSpaceNumber(from name: String) -> String? {
        var numberStart = name.endIndex
        while numberStart > name.startIndex {
            let previous = name.index(before: numberStart)
            guard name[previous].isNumber else { break }
            numberStart = previous
        }
        guard numberStart < name.endIndex, numberStart > name.startIndex else { return nil }
        let spaceIndex = name.index(before: numberStart)
        guard name[spaceIndex] == " ", spaceIndex > name.startIndex else { return nil }
        return String(name[..<spaceIndex])
    }
}
