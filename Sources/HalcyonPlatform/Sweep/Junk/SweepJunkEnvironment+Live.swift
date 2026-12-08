import AppKit
import Darwin
import Foundation

private func sweepJunkLStat(_ url: URL) -> stat? {
    var info = stat()
    guard url.path.withCString({ lstat($0, &info) }) == 0 else { return nil }
    return info
}

private func sweepJunkAdd(_ value: Int64, to total: inout Int64) {
    let (sum, overflow) = total.addingReportingOverflow(max(0, value))
    total = overflow ? .max : sum
}

private func sweepJunkMeasure(_ url: URL) -> SweepUsage? {
    guard !Task.isCancelled else { return nil }
    guard let pathPointer = url.path.withCString({ strdup($0) }) else { return nil }
    defer { free(pathPointer) }

    var paths: [UnsafeMutablePointer<CChar>?] = [pathPointer, nil]
    let options = Int32(FTS_PHYSICAL) | Int32(FTS_NOCHDIR) | Int32(FTS_XDEV)
    guard let stream = paths.withUnsafeMutableBufferPointer({ buffer in
        fts_open(buffer.baseAddress, options, nil)
    }) else { return nil }
    defer { _ = fts_close(stream) }

    var firstEntry = true
    var allocated: Int64 = 0
    var logical: Int64 = 0
    while true {
        guard !Task.isCancelled else { return nil }
        errno = 0
        guard let entry = fts_read(stream) else {
            guard errno == 0, !firstEntry else { return nil }
            return SweepUsage(allocated: allocated, logical: logical)
        }

        let item = entry.pointee
        let info = Int32(item.fts_info)
        if firstEntry {
            firstEntry = false
            // The requested root must be a readable directory; physical traversal never follows a symlink.
            guard info == Int32(FTS_D) else { return nil }
        }
        if info == Int32(FTS_DNR) || info == Int32(FTS_ERR) || info == Int32(FTS_NS) {
            return nil
        }
        guard info != Int32(FTS_DP), let statPointer = item.fts_statp else { continue }

        let entryStat = statPointer.pointee
        let blocks = max(0, Int64(entryStat.st_blocks))
        let (entryAllocated, overflow) = blocks.multipliedReportingOverflow(by: 512)
        sweepJunkAdd(overflow ? .max : entryAllocated, to: &allocated)
        sweepJunkAdd(Int64(entryStat.st_size), to: &logical)
    }
}

extension SweepJunkEnvironment {
    package static func live() async -> SweepJunkEnvironment {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let hasFullDiskAccess = FullDiskAccessProbe.openError() == 0
        let now = Date()

        let runningApplications = await MainActor.run {
            NSWorkspace.shared.runningApplications.reduce(into: [String: String]()) { result, application in
                guard let bundleIdentifier = application.bundleIdentifier else { return }
                result[bundleIdentifier.lowercased()] = application.localizedName ?? bundleIdentifier
            }
        }
        let runningBundleIdentifiers = Set(runningApplications.keys)
        let installedApplications = SweepInstalledApplications.live()
        let simulatorDevices = SweepSimulatorDevices.live()
        let scanner = await SweepScanner.live(indexStore: nil)

        let entryKind: @Sendable (URL) -> SweepJunkEntryKind? = { url in
            guard let info = sweepJunkLStat(url) else { return nil }
            switch info.st_mode & S_IFMT {
            case S_IFDIR: return .directory
            case S_IFREG: return .file
            case S_IFLNK: return .symbolicLink
            default: return .other
            }
        }
        let scanFolder: @Sendable (URL) async throws -> SweepInventory = { url in
            try await scanner.scanResolvingOwners(.folder(url), progress: { _ in })
        }
        let measure: @Sendable (URL) -> SweepUsage? = { url in
            sweepJunkMeasure(url)
        }
        let modificationDate: @Sendable (URL) -> Date? = { url in
            guard let info = sweepJunkLStat(url) else { return nil }
            return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
                       + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        }
        let leftoverBundleIdentifier: @Sendable (String) -> String? = { name in
            installedApplications.leftoverBundleIdentifier(forEntryNamed: name,
                                                           running: runningBundleIdentifiers)
        }
        let unavailableSimulatorDevice: @Sendable (URL) -> String? = { url in
            simulatorDevices.unavailableDeviceDescription(at: url)
        }

        return SweepJunkEnvironment(
            home: home,
            hasFullDiskAccess: hasFullDiskAccess,
            now: now,
            entryKind: entryKind,
            scanFolder: scanFolder,
            measure: measure,
            modificationDate: modificationDate,
            runningApplications: runningApplications,
            leftoverBundleIdentifier: leftoverBundleIdentifier,
            unavailableSimulatorDevice: unavailableSimulatorDevice)
    }
}

extension SweepJunkScanner {
    package static func live() async -> SweepJunkScanner {
        SweepJunkScanner(environment: await .live())
    }
}
