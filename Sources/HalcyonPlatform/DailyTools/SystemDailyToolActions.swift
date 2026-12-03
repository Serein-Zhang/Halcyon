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

private enum ExternalDiskEjector {
    static let executable = URL(fileURLWithPath: "/usr/sbin/diskutil")

    private struct DiskList: Decodable {
        let identifiers: [String]

        enum CodingKeys: String, CodingKey { case identifiers = "WholeDisks" }
    }

    private struct DiskInfo: Decodable {
        let identifier: String
        let whole: Bool
        let internalDisk: Bool
        let kind: String
        let mediaName: String?

        enum CodingKeys: String, CodingKey {
            case identifier = "DeviceIdentifier"
            case whole = "WholeDisk"
            case internalDisk = "Internal"
            case kind = "VirtualOrPhysical"
            case mediaName = "MediaName"
        }
    }

    static func eject() async throws -> [DailyExternalDiskResult] {
        try Task.checkCancellation()
        // A BSD name can be reused. Record the media IDs before diskutil takes its snapshot,
        // then check the same ID again immediately before launching an eject.
        let identities = try mediaIdentities()
        let list = try await DailyToolsProcess.run(executable, arguments: ["list", "-plist", "external", "physical"])
        let identifiers: [String]
        do {
            identifiers = try PropertyListDecoder().decode(DiskList.self, from: list.stdout).identifiers
        } catch {
            throw DailyToolsPlatformError.operationFailed(
                String(localized: "无法读取外置物理磁盘列表：\(error.localizedDescription)"))
        }
        guard identifiers.allSatisfy(isWholeDiskIdentifier), Set(identifiers).count == identifiers.count else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "系统返回了无效的整盘标识。"))
        }
        try Task.checkCancellation()

        var results: [DailyExternalDiskResult] = []
        results.reserveCapacity(identifiers.count)
        for id in identifiers {
            var name = id
            let outcome: DailyExternalDiskResult.Outcome
            do {
                try Task.checkCancellation()
                guard let expected = identities[id] else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "无法确认磁盘身份，未尝试推出。"))
                }
                let device = "/dev/\(id)"
                let inspection = try await DailyToolsProcess.run(executable, arguments: ["info", "-plist", device])
                let info = try PropertyListDecoder().decode(DiskInfo.self, from: inspection.stdout)
                guard info.identifier == id, info.whole, !info.internalDisk, info.kind == "Physical" else {
                    throw DailyToolsPlatformError.operationFailed(
                        String(localized: "无法再次确认这是外置物理整盘，未尝试推出。"))
                }
                if let mediaName = info.mediaName, !mediaName.isEmpty { name = mediaName }
                _ = try await DailyToolsProcess.run(executable, arguments: ["eject", device]) {
                    guard currentMediaIdentity(for: id) == expected else {
                        throw DailyToolsPlatformError.operationFailed(
                            String(localized: "磁盘已移除、更换或无法辨认，未尝试推出。"))
                    }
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

    private static func isWholeDiskIdentifier(_ identifier: String) -> Bool {
        guard identifier.hasPrefix("disk") else { return false }
        let digits = identifier.utf8.dropFirst(4)
        return !digits.isEmpty && digits.allSatisfy { (48...57).contains($0) }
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
                .takeRetainedValue() as? String, isWholeDiskIdentifier(id) else { continue }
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
