import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation
import IOKit
import IOKit.storage

@MainActor
package final class SystemDailyToolActions: DailyToolsActionsSystem {
    private static let pmset = URL(fileURLWithPath: "/usr/bin/pmset")
    private static let screenSaver = URL(
        fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app", isDirectory: true)
    private var inFlight: Set<DailyToolAction> = []
    private let clipboardTools = ClipboardTools()

    package init() {}

    package func availability(for action: DailyToolAction) -> DailyToolActionAvailability {
        switch action {
        case .sleepDisplay:
            guard FileManager.default.isExecutableFile(atPath: Self.pmset.path) else {
                return .unavailable(reason: String(localized: "系统的 pmset 不存在或不可执行。"))
            }
        case .lockScreen:
            guard AXIsProcessTrusted() else {
                return .unavailable(
                    reason: String(localized: "锁定屏幕需要辅助功能权限。"), permission: .accessibility)
            }
            // Posting uses Accessibility, not the Input Monitoring permission for listening.
            guard CGPreflightPostEventAccess() else {
                return .unavailable(
                    reason: String(localized: "系统尚未允许清晏发送锁屏快捷键。"), permission: .accessibility)
            }
        case .startScreenSaver:
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: Self.screenSaver.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else {
                return .unavailable(reason: String(localized: "找不到系统的屏幕保护程序。"))
            }
        case .ejectExternalDisks:
            guard FileManager.default.isExecutableFile(atPath: ExternalDiskEjector.executable.path) else {
                return .unavailable(reason: String(localized: "系统的 diskutil 不存在或不可执行。"))
            }
        case .undoClipboardChange:
            return clipboardTools.availability(for: action)
        case .pickColor, .plainTextClipboard, .recognizeClipboardText, .clearClipboard, .quitApplications:
            break
        }
        return .ready
    }
    package func perform(_ request: DailyToolActionRequest) async throws -> DailyToolActionResult {
        let action = request.action
        try Task.checkCancellation()
        if case .unavailable(let reason, let permission) = availability(for: action) {
            if let permission { throw DailyToolsPlatformError.permissionDenied(reason, permission) }
            throw DailyToolsPlatformError.unavailable(reason)
        }
        guard inFlight.insert(action).inserted else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "此操作正在进行。"))
        }
        defer { inFlight.remove(action) }

        switch action {
        case .sleepDisplay:
            let output = try await DailyToolsProcess.run(Self.pmset, arguments: ["displaysleepnow"])
            if !output.diagnostic.isEmpty {
                throw DailyToolsPlatformError.operationFailed(
                    String(localized: "pmset 报告：\(output.diagnostic)"))
            }
        case .lockScreen:
            try await lockScreen()
        case .startScreenSaver:
            try await startScreenSaver()
        case .pickColor:
            return try await clipboardTools.pickColor()
        case .plainTextClipboard:
            return try clipboardTools.plainTextClipboard()
        case .recognizeClipboardText:
            return try await clipboardTools.recognizeClipboardText()
        case .clearClipboard:
            return try clipboardTools.clearClipboard()
        case .undoClipboardChange:
            return try clipboardTools.undoClipboardChange()
        case .quitApplications:
            return .quitApplications(
                try await ApplicationQuitter.quitApplications(request.confirmedApplications))
        case .ejectExternalDisks:
            return .ejectedExternalDisks(try await ExternalDiskEjector.eject())
        }
        return .completed
    }

    private func lockScreen() async throws {
        let key = CGKeyCode(kVK_ANSI_Q)
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "无法创建锁屏快捷键事件。"))
        }
        keyDown.flags = [.maskControl, .maskCommand]
        keyUp.flags = keyDown.flags

        let name = Notification.Name("com.apple.screenIsLocked")
        let center = DistributedNotificationCenter.default()
        let (events, continuation) = AsyncStream<ContinuousClock.Instant>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let observer = ScreenLockObserver(continuation)
        // AppKit suspends normal delivery when the app loses focus, including during lock.
        center.addObserver(
            observer, selector: #selector(ScreenLockObserver.didLock(_:)), name: name,
            object: nil, suspensionBehavior: .deliverImmediately)
        defer {
            center.removeObserver(observer, name: name, object: nil)
            continuation.finish()
        }

        try Task.checkCancellation()
        let clock = ContinuousClock()
        let sentAt = clock.now
        let deadline = sentAt + .seconds(3)
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)

        // Posting has no success return. Only observe a lock notification within this request window.
        // There is no public readback here for a session that was already locked.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for await time in events where time >= sentAt && time <= deadline { return }
                throw CancellationError()
            }
            group.addTask {
                try await clock.sleep(until: deadline)
                throw DailyToolsPlatformError.operationFailed(
                    String(localized: "未收到系统锁屏通知，无法确认屏幕已锁定。"))
            }
            defer { group.cancelAll() }
            _ = try await group.next()
            try Task.checkCancellation()
        }
    }

    private func startScreenSaver() async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.promptsUserIfNeeded = false
        configuration.addsToRecentItems = false
        configuration.allowsRunningApplicationSubstitution = false
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            NSWorkspace.shared.openApplication(at: Self.screenSaver, configuration: configuration) { @Sendable app, error in
                if let error {
                    continuation.resume(throwing: DailyToolsPlatformError.operationFailed(
                        String(localized: "无法启动屏幕保护程序：\(error.localizedDescription)")))
                } else if let app, !app.isTerminated {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: DailyToolsPlatformError.operationFailed(
                        String(localized: "系统未确认屏幕保护程序已启动。")))
                }
            }
        }
    }
}

private final class ScreenLockObserver: NSObject {
    private let continuation: AsyncStream<ContinuousClock.Instant>.Continuation

    init(_ continuation: AsyncStream<ContinuousClock.Instant>.Continuation) {
        self.continuation = continuation
    }

    @objc func didLock(_: Notification) {
        continuation.yield(ContinuousClock().now)
    }
}

struct ExternalDiskInfo: Decodable, Equatable, Sendable {
    let identifier: String
    let whole: Bool
    let internalDisk: Bool
    let kind: String?
    let mediaName: String?
    let busProtocol: String?
    let ejectable: Bool?
    let parentWholeDisk: String?
    let apfsPhysicalStores: [String]?

    enum CodingKeys: String, CodingKey {
        case identifier = "DeviceIdentifier"
        case whole = "WholeDisk"
        case internalDisk = "Internal"
        case kind = "VirtualOrPhysical"
        case mediaName = "MediaName"
        case busProtocol = "BusProtocol"
        case ejectable = "Ejectable"
        case parentWholeDisk = "ParentWholeDisk"
        case apfsPhysicalStores = "APFSPhysicalStores"
    }
}

private struct ExternalDiskAPFSPhysicalStore: Decodable {
    let identifier: String

    enum CodingKeys: String, CodingKey {
        case identifier = "APFSPhysicalStore"
    }
}

extension ExternalDiskInfo {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try values.decode(String.self, forKey: .identifier)
        whole = try values.decode(Bool.self, forKey: .whole)
        internalDisk = try values.decode(Bool.self, forKey: .internalDisk)
        kind = try values.decodeIfPresent(String.self, forKey: .kind)
        mediaName = try values.decodeIfPresent(String.self, forKey: .mediaName)
        busProtocol = try values.decodeIfPresent(String.self, forKey: .busProtocol)
        ejectable = try values.decodeIfPresent(Bool.self, forKey: .ejectable)
        parentWholeDisk = try values.decodeIfPresent(String.self, forKey: .parentWholeDisk)

        guard values.contains(.apfsPhysicalStores) else {
            apfsPhysicalStores = nil
            return
        }
        if try values.decodeNil(forKey: .apfsPhysicalStores) {
            apfsPhysicalStores = nil
        } else if let storeIdentifiers = try? values.decode([String].self, forKey: .apfsPhysicalStores) {
            apfsPhysicalStores = storeIdentifiers
        } else {
            apfsPhysicalStores = try values.decode(
                [ExternalDiskAPFSPhysicalStore].self, forKey: .apfsPhysicalStores)
                .map(\.identifier)
        }
    }
}

struct ExternalDiskVolumeInfo: Equatable, Sendable {
    let mountPath: String
    let deviceIdentifier: String
    let name: String
    let isBrowsable: Bool?
    let isLocal: Bool?
}

enum ExternalDiskEjectRules {
    enum Kind: Equatable, Sendable {
        case physical
        case diskImage
    }

    struct Candidate: Equatable, Sendable {
        let rootIdentifier: String
        let name: String
        let kind: Kind
    }

    static func isWholeDiskIdentifier(_ identifier: String) -> Bool {
        let components = diskIdentifierComponents(identifier)
        return components?.count == 1
    }

    static func isDeviceIdentifier(_ identifier: String) -> Bool {
        diskIdentifierComponents(identifier) != nil
    }

    static func isDirectVolumesMountPoint(_ path: String) -> Bool {
        let prefix = "/Volumes/"
        guard path.hasPrefix(prefix) else { return false }
        let name = path.dropFirst(prefix.count)
        return !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    static func physicalCandidate(
        for disk: ExternalDiskInfo,
        externalIdentifiers: Set<String>
    ) -> Candidate? {
        guard isWholeDiskIdentifier(disk.identifier),
              externalIdentifiers.contains(disk.identifier),
              disk.whole, !disk.internalDisk, disk.kind == "Physical"
        else { return nil }

        let name = disk.mediaName.flatMap { $0.isEmpty ? nil : $0 } ?? disk.identifier
        return Candidate(rootIdentifier: disk.identifier, name: name, kind: .physical)
    }

    static func imageCandidates(
        for volume: ExternalDiskVolumeInfo,
        diskInfos: [String: ExternalDiskInfo]
    ) -> [Candidate]? {
        guard isDirectVolumesMountPoint(volume.mountPath),
              volume.isBrowsable == true,
              volume.isLocal == true,
              !volume.name.isEmpty,
              isDeviceIdentifier(volume.deviceIdentifier),
              let roots = imageRoots(startingAt: volume.deviceIdentifier, diskInfos: diskInfos),
              !roots.isEmpty
        else { return nil }

        return roots.sorted().map {
            Candidate(rootIdentifier: $0, name: volume.name, kind: .diskImage)
        }
    }

    static func isDiskImageRoot(_ disk: ExternalDiskInfo) -> Bool {
        // An APFS container synthesized from an image also reports itself as a virtual disk
        // image, but it lists physical stores; only the attached image itself has none.
        isWholeDiskIdentifier(disk.identifier)
            && disk.whole
            && !disk.internalDisk
            && disk.kind == "Virtual"
            && disk.busProtocol == "Disk Image"
            && disk.ejectable == true
            && (disk.apfsPhysicalStores ?? []).isEmpty
    }

    private static func imageRoots(
        startingAt identifier: String,
        diskInfos: [String: ExternalDiskInfo]
    ) -> Set<String>? {
        var path = Set<String>()

        func resolve(_ id: String, depth: Int) -> Set<String>? {
            guard depth < 32, isDeviceIdentifier(id), !path.contains(id),
                  let disk = diskInfos[id], disk.identifier == id
            else { return nil }
            path.insert(id)
            defer { path.remove(id) }

            if isDiskImageRoot(disk) { return [id] }

            if let stores = disk.apfsPhysicalStores, !stores.isEmpty {
                var roots = Set<String>()
                for store in stores {
                    guard let storeRoots = resolve(store, depth: depth + 1) else { return nil }
                    roots.formUnion(storeRoots)
                }
                return roots.isEmpty ? nil : roots
            }

            guard !disk.whole,
                  let parent = disk.parentWholeDisk,
                  parent != id,
                  isWholeDiskIdentifier(parent)
            else { return nil }
            return resolve(parent, depth: depth + 1)
        }

        return resolve(identifier, depth: 0)
    }

    private static func diskIdentifierComponents(_ identifier: String) -> [Substring]? {
        guard identifier.hasPrefix("disk") else { return nil }
        let suffix = identifier.dropFirst(4)
        let components = suffix.split(separator: "s", omittingEmptySubsequences: false)
        guard (components.count == 1 || components.count == 2),
              components.allSatisfy({ component in !component.isEmpty && component.utf8.allSatisfy { (48...57).contains($0) } })
        else { return nil }
        return components
    }
}

private enum ExternalDiskEjector {
    static let executable = URL(fileURLWithPath: "/usr/sbin/diskutil")

    private struct DiskList: Decodable {
        let identifiers: [String]

        enum CodingKeys: String, CodingKey { case identifiers = "WholeDisks" }
    }

    private struct MountedImageCandidate {
        let candidate: ExternalDiskEjectRules.Candidate
        let volume: ExternalDiskVolumeInfo
    }

    static func eject() async throws -> [DailyExternalDiskResult] {
        try Task.checkCancellation()
        // A BSD name can be reused. Record media IDs before diskutil takes its snapshot,
        // then check the same ID again immediately before each eject.
        let identities = try mediaIdentities()
        let list = try await DailyToolsProcess.run(executable, arguments: ["list", "-plist", "external", "physical"])
        let identifiers: [String]
        do {
            identifiers = try PropertyListDecoder().decode(DiskList.self, from: list.stdout).identifiers
        } catch {
            throw DailyToolsPlatformError.operationFailed(
                String(localized: "无法读取外置物理磁盘列表：\(error.localizedDescription)"))
        }
        guard identifiers.allSatisfy(ExternalDiskEjectRules.isWholeDiskIdentifier),
              Set(identifiers).count == identifiers.count
        else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "系统返回了无效的整盘标识。"))
        }
        try Task.checkCancellation()

        let physicalIdentifiers = Set(identifiers)
        let images = await mountedDiskImageCandidates()
        var results: [DailyExternalDiskResult] = []
        results.reserveCapacity(identifiers.count + images.count)

        for id in identifiers {
            var name = id
            let outcome: DailyExternalDiskResult.Outcome
            do {
                try Task.checkCancellation()
                guard let expected = identities[id] else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "无法确认磁盘身份，未尝试推出。"))
                }
                let info = try await diskInfo(forDeviceIdentifier: id)
                guard info.identifier == id,
                      let candidate = ExternalDiskEjectRules.physicalCandidate(
                        for: info, externalIdentifiers: physicalIdentifiers)
                else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "无法再次确认这是外置物理整盘，未尝试推出。"))
                }
                name = candidate.name
                _ = try await DailyToolsProcess.run(executable, arguments: ["eject", "/dev/\(id)"]) {
                    guard currentMediaIdentity(for: id) == expected else {
                        throw DailyToolsPlatformError.operationFailed(
                            String(localized: "磁盘已移除、更换或无法辨认，未尝试推出。"))
                    }
                }
                guard await isDeviceGone(id) else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "系统报告已推出，但磁盘仍在。"))
                }
                outcome = .ejected
            } catch is CancellationError {
                if results.isEmpty { throw CancellationError() }
                outcome = .failed(String(localized: "操作已取消，未尝试推出此磁盘。"))
            } catch {
                outcome = .failed(error.localizedDescription)
            }
            results.append(DailyExternalDiskResult(id: id, name: name, outcome: outcome))
        }

        for image in images where !physicalIdentifiers.contains(image.candidate.rootIdentifier) {
            let id = image.candidate.rootIdentifier
            var name = image.candidate.name
            let outcome: DailyExternalDiskResult.Outcome
            do {
                try Task.checkCancellation()
                guard let expected = identities[id] else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "无法确认磁盘身份，未尝试推出。"))
                }
                guard await isCurrentImageCandidate(image) else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "磁盘映像已卸载、变化或不再符合推出条件，未尝试推出。"))
                }
                let info = try await diskInfo(forDeviceIdentifier: id)
                guard info.identifier == id, ExternalDiskEjectRules.isDiskImageRoot(info) else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "无法再次确认这是可推出的本地磁盘映像，未尝试推出。"))
                }
                name = image.candidate.name
                _ = try await DailyToolsProcess.run(executable, arguments: ["eject", "/dev/\(id)"]) {
                    guard currentMediaIdentity(for: id) == expected else {
                        throw DailyToolsPlatformError.operationFailed(
                            String(localized: "磁盘已移除、更换或无法辨认，未尝试推出。"))
                    }
                }
                guard await isDeviceGone(id) else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "系统报告已推出，但磁盘仍在。"))
                }
                outcome = .ejected
            } catch is CancellationError {
                if results.isEmpty { throw CancellationError() }
                outcome = .failed(String(localized: "操作已取消，未尝试推出此磁盘。"))
            } catch {
                outcome = .failed(error.localizedDescription)
            }
            results.append(DailyExternalDiskResult(id: id, name: name, outcome: outcome))
        }
        return results
    }

    private static func mountedDiskImageCandidates() async -> [MountedImageCandidate] {
        let resourceKeys: Set<URLResourceKey> = [
            .volumeIsBrowsableKey, .volumeIsLocalKey, .volumeNameKey,
        ]
        let volumes = (FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: Array(resourceKeys), options: []) ?? [])
            .sorted { $0.path < $1.path }
        var candidates: [MountedImageCandidate] = []
        var seenRoots = Set<String>()

        for url in volumes {
            guard ExternalDiskEjectRules.isDirectVolumesMountPoint(url.path),
                  let volume = await mountedVolumeInfo(at: url.path),
                  let volumeDisk = try? await diskInfo(at: volume.mountPath)
            else { continue }

            let infos = await diskInfoGraph(startingAt: volumeDisk)
            guard let imageCandidates = ExternalDiskEjectRules.imageCandidates(
                for: volume, diskInfos: infos)
            else { continue }
            for candidate in imageCandidates where seenRoots.insert(candidate.rootIdentifier).inserted {
                candidates.append(MountedImageCandidate(candidate: candidate, volume: volume))
            }
        }
        return candidates
    }

    private static func mountedVolumeInfo(at path: String) async -> ExternalDiskVolumeInfo? {
        guard ExternalDiskEjectRules.isDirectVolumesMountPoint(path) else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [
            .volumeIsBrowsableKey, .volumeIsLocalKey, .volumeNameKey,
        ]),
              let name = values.volumeName, !name.isEmpty,
              let isBrowsable = values.volumeIsBrowsable,
              let isLocal = values.volumeIsLocal
        else { return nil }
        // Never ask diskutil about network shares or hidden mounts; they are never candidates.
        guard isLocal, isBrowsable, let info = try? await diskInfo(at: path) else { return nil }
        return ExternalDiskVolumeInfo(
            mountPath: path,
            deviceIdentifier: info.identifier,
            name: name,
            isBrowsable: isBrowsable,
            isLocal: isLocal)
    }

    private static func isCurrentImageCandidate(_ image: MountedImageCandidate) async -> Bool {
        guard let volume = await mountedVolumeInfo(at: image.volume.mountPath),
              let volumeDisk = try? await diskInfo(at: volume.mountPath)
        else { return false }
        let infos = await diskInfoGraph(startingAt: volumeDisk)
        return ExternalDiskEjectRules.imageCandidates(for: volume, diskInfos: infos)?
            .contains { $0.rootIdentifier == image.candidate.rootIdentifier } == true
    }

    private static func diskInfoGraph(startingAt initial: ExternalDiskInfo) async -> [String: ExternalDiskInfo] {
        var infos = [initial.identifier: initial]
        var pending = [initial.identifier]
        var visited = Set<String>()

        while let id = pending.popLast() {
            guard visited.insert(id).inserted, let info = infos[id],
                  !ExternalDiskEjectRules.isDiskImageRoot(info)
            else { continue }

            let references: [String]
            if let stores = info.apfsPhysicalStores, !stores.isEmpty {
                references = stores
            } else if !info.whole, let parent = info.parentWholeDisk {
                references = [parent]
            } else {
                continue
            }

            for reference in references where infos[reference] == nil {
                guard ExternalDiskEjectRules.isDeviceIdentifier(reference),
                      let referencedInfo = try? await diskInfo(forDeviceIdentifier: reference)
                else { continue }
                infos[reference] = referencedInfo
                pending.append(reference)
            }
        }
        return infos
    }

    private static func diskInfo(forDeviceIdentifier identifier: String) async throws -> ExternalDiskInfo {
        guard ExternalDiskEjectRules.isDeviceIdentifier(identifier) else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "系统返回了无效的磁盘标识。"))
        }
        return try await diskInfo(at: "/dev/\(identifier)")
    }

    private static func diskInfo(at path: String) async throws -> ExternalDiskInfo {
        let output = try await DailyToolsProcess.run(executable, arguments: ["info", "-plist", path])
        do {
            return try PropertyListDecoder().decode(ExternalDiskInfo.self, from: output.stdout)
        } catch {
            throw DailyToolsPlatformError.operationFailed(
                String(localized: "无法读取磁盘信息：\(error.localizedDescription)"))
        }
    }

    private static func isDeviceGone(_ identifier: String) async -> Bool {
        for attempt in 0..<20 {
            if currentMediaIdentity(for: identifier) == nil { return true }
            if Task.isCancelled || attempt == 19 { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private static func mediaIdentities() throws -> [String: UInt64] {
        guard let matching = IOServiceMatching(kIOMediaClass) else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "无法读取系统磁盘身份。"))
        }
        var iterator: io_iterator_t = 0
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard status == KERN_SUCCESS else {
            throw DailyToolsPlatformError.operationFailed(
                String(localized: "无法读取系统磁盘身份（系统错误 \(String(status))）。"))
        }
        defer { IOObjectRelease(iterator) }

        var identities: [String: UInt64] = [:]
        while case let media = IOIteratorNext(iterator), media != 0 {
            defer { IOObjectRelease(media) }
            guard let id = IORegistryEntryCreateCFProperty(media, kIOBSDNameKey as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String, ExternalDiskEjectRules.isWholeDiskIdentifier(id) else { continue }
            var identity: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(media, &identity) == KERN_SUCCESS {
                identities[id] = identity
            }
        }
        return identities
    }

    private static func currentMediaIdentity(for id: String) -> UInt64? {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, id) else { return nil }
        let media = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }
        var identity: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(media, &identity) == KERN_SUCCESS ? identity : nil
    }
}

private enum DailyToolsProcess {
    struct Output {
        let stdout: Data
        let diagnostic: String
    }

    static func run(
        _ executable: URL, arguments: [String], beforeLaunch: @Sendable () throws -> Void = {}
    ) async throws -> Output {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        try Task.checkCancellation()
        try beforeLaunch()
        try Task.checkCancellation()
        do {
            try process.run()
        } catch {
            throw DailyToolsPlatformError.operationFailed(
                String(localized: "无法启动 \(executable.lastPathComponent)：\(error.localizedDescription)"))
        }

        // Drain both pipes concurrently off the main actor. After launch, wait for the actual
        // system result even if the Swift task is cancelled; never interrupt an eject in progress.
        async let standardOutput = read(stdout.fileHandleForReading)
        let standardError = try await read(stderr.fileHandleForReading, waitingFor: process)
        let data = try await standardOutput
        let diagnostic = text(in: standardError)
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let program = executable.lastPathComponent
            let status = String(process.terminationStatus)
            let summary = process.terminationReason == .exit
                ? String(localized: "\(program) 执行失败（退出码 \(status)）。")
                : String(localized: "\(program) 被信号 \(status) 终止。")
            let detail = diagnostic.isEmpty ? text(in: data) : diagnostic
            throw DailyToolsPlatformError.operationFailed(detail.isEmpty ? summary : "\(summary)\n\(detail)")
        }
        return Output(stdout: data, diagnostic: diagnostic)
    }

    private static func read(_ handle: FileHandle, waitingFor process: Process? = nil) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try handle.readToEnd() ?? Data() }
                try? handle.close()
                process?.waitUntilExit()
                continuation.resume(with: result)
            }
        }
    }

    private static func text(in data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
