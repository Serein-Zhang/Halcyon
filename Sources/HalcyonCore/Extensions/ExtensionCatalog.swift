import Foundation
import HalcyonPlatform

package struct ExtensionDefinition: Sendable, Equatable {
    package let source: URL
    package let directory: URL
    package let executable: URL
    package let manifest: ExtensionManifest
    package let fingerprint: String
    package let isQuarantined: Bool
}

package struct ExtensionCandidate: Identifiable, Sendable, Equatable {
    package var id: URL { source }
    package let source: URL
    package let directory: URL
    package let declaredID: String?
    package let definition: ExtensionDefinition?
    package let issues: [ExtensionValidationIssue]
}

package enum ExtensionCatalog {
    package static func scan(paths: ExtensionPaths, locale: ExtensionLocale) throws -> [ExtensionCandidate] {
        let root = try paths.prepareRoot()
        let entries = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil)
        var candidates: [ExtensionCandidate] = []
        for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            // Foundation may canonicalize the temp directory or its parents when enumerating;
            // retain the logical root and final link name as the stable discovery identifier.
            let source = root.appendingPathComponent(entry.lastPathComponent, isDirectory: true)
            let directory = source.resolvingSymlinksInPath()
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
                isDirectory.boolValue,
                ExtensionFiles.hasDirectoryEntry(directory.appendingPathComponent("manifest.json")) {
                candidates.append(inspect(source: source, directory: directory, locale: locale))
            }
        }
        let indexByID = Dictionary(grouping: candidates.indices.compactMap { index in
            candidates[index].declaredID.map { (id: $0, index: index) }
        }, by: \.id)
        for duplicates in indexByID.values where duplicates.count > 1 {
            for duplicate in duplicates {
                let candidate = candidates[duplicate.index]
                let names = duplicates.lazy.filter { $0.index != duplicate.index }
                    .map { candidates[$0.index].source.lastPathComponent }.joined(separator: ", ")
                candidates[duplicate.index] = .init(
                    source: candidate.source, directory: candidate.directory, declaredID: duplicate.id,
                    definition: nil, issues: candidate.issues + [
                        .init("id", String(localized: "此标识也被下列扩展文件夹使用：\(names)"))
                    ])
            }
        }
        return candidates
    }

    package static func inspect(directory source: URL, locale: ExtensionLocale) -> ExtensionCandidate {
        inspect(source: source, directory: source.resolvingSymlinksInPath(), locale: locale)
    }

    private static func inspect(source: URL, directory: URL, locale: ExtensionLocale) -> ExtensionCandidate {
        let manifestLink = directory.appendingPathComponent("manifest.json")
        let manifestFile = manifestLink.resolvingSymlinksInPath()
        var declaredID: String?
        func invalid(_ issues: [ExtensionValidationIssue]) -> ExtensionCandidate {
            ExtensionCandidate(source: source, directory: directory, declaredID: declaredID,
                               definition: nil, issues: issues)
        }
        let bytes: Data
        do {
            bytes = try ExtensionFiles.manifestBytes(at: manifestFile)
        } catch {
            return invalid([.init("manifest.json", String(localized: "找不到可读取的清单文件。"))])
        }
        let manifest: ExtensionManifest
        do {
            let fields = try ExtensionManifest.document(bytes)
            if let id = fields["id"] as? String, ExtensionManifest.isValidID(id) { declaredID = id }
            manifest = try ExtensionManifest.decode(fields, locale: locale)
        } catch let error as ExtensionValidationError {
            return invalid(error.issues)
        } catch {
            return invalid([.init("manifest.json", String(localized: "清单必须是有效的 JSON 对象。"))])
        }
        let entry = directory.appendingPathComponent(manifest.entry)
        let executable = entry.resolvingSymlinksInPath()
        let prefix = directory.path.hasSuffix("/") ? directory.path : "\(directory.path)/"
        guard executable.path.hasPrefix(prefix), executable.path != directory.path else {
            return invalid([.init("entry", String(localized: "解析符号链接后，入口必须仍在扩展文件夹内。"))])
        }
        guard ExtensionFiles.isExecutable(executable) else {
            return invalid([.init("entry", String(localized: "入口不存在，或当前用户没有执行权限。"))])
        }
        let fingerprint: String
        do {
            fingerprint = try ExtensionFiles.fingerprint(manifest: bytes, executable: executable)
        } catch {
            return invalid([.init("entry", String(localized: "入口必须是可读取的普通文件。"))])
        }
        let quarantined = ExtensionFiles.isQuarantined(manifestLink) || ExtensionFiles.isQuarantined(entry)
        return .init(
            source: source, directory: directory, declaredID: manifest.id,
            definition: .init(source: source, directory: directory, executable: executable,
                              manifest: manifest, fingerprint: fingerprint, isQuarantined: quarantined),
            issues: [])
    }
}
