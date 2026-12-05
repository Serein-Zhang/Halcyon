import Foundation

package enum SweepDuplicateKeeper {
    package static func ranked(_ files: [SweepDuplicateFile], home: URL) -> [SweepDuplicateFile] {
        let homePath = normalizedPath(home.standardizedFileURL.path)
        let rankedFiles = files.enumerated().map { index, file in
            let path = file.url.standardizedFileURL.path
            return RankedFile(
                file: file,
                index: index,
                locationScore: locationScore(for: normalizedPath(path), homePath: homePath),
                looksLikeCopy: looksLikeCopy(file.url),
                path: path,
                pathLength: path.utf8.count
            )
        }

        return rankedFiles.sorted(by: comesBefore).map(\.file)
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

    private static func looksLikeCopy(_ url: URL) -> Bool {
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        if [" copy", " 副本", " 拷贝"].contains(where: { name.contains($0) }) { return true }

        if name.last == ")", let openingParenthesis = name.lastIndex(of: "(") {
            let digits = name[name.index(after: openingParenthesis)..<name.index(before: name.endIndex)]
            if !digits.isEmpty && digits.allSatisfy(\.isNumber) { return true }
        }

        var numberStart = name.endIndex
        while numberStart > name.startIndex {
            let previous = name.index(before: numberStart)
            guard name[previous].isNumber else { break }
            numberStart = previous
        }
        if numberStart < name.endIndex, numberStart > name.startIndex,
           name[name.index(before: numberStart)] == " " {
            return true
        }

        return false
    }
}
