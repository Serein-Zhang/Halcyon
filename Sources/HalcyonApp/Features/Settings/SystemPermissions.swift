import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// The optional macOS privacy permissions Halcyon can use. Halcyon never asks for them by itself:
/// it only reads their state with calls that cannot raise a system prompt, and opens System
/// Settings when the user presses a button.
enum SystemPermission: String, CaseIterable, Identifiable {
    case fullDiskAccess, accessibility, inputMonitoring

    var id: Self { self }

    init(_ permission: DailyToolsPermission) {
        switch permission {
        case .accessibility: self = .accessibility
        case .inputMonitoring: self = .inputMonitoring
        }
    }

    var title: String {
        switch self {
        case .fullDiskAccess: String(localized: "完全磁盘访问")
        case .accessibility: String(localized: "辅助功能")
        case .inputMonitoring: String(localized: "输入监控")
        }
    }

    var symbol: String {
        switch self {
        case .fullDiskAccess: "internaldrive"
        case .accessibility: "accessibility"
        case .inputMonitoring: "keyboard"
        }
    }

    /// What the permission lets Halcyon do.
    var purpose: String {
        switch self {
        case .fullDiskAccess:
            String(localized: "让拂尘读取受系统保护的位置，例如邮件、Safari 和其他 App 的数据，统计更完整。")
        case .accessibility:
            String(localized: "让日常工具的「键盘清洁」临时屏蔽键盘，让「锁定屏幕」发送系统的锁屏快捷键。")
        case .inputMonitoring:
            String(localized: "让「键盘清洁」在你设定的时长内拦下按键。")
        }
    }

    /// What is missing without it.
    var withoutIt: String {
        switch self {
        case .fullDiskAccess:
            String(localized: "不允许时拂尘照常扫描，读不到的位置记为未读，不会当成空的。")
        case .accessibility:
            String(localized: "不允许时这两个工具不可用，其余功能不受影响。")
        case .inputMonitoring:
            String(localized: "不允许时无法清洁键盘，其余功能不受影响。")
        }
    }

    /// Extra guidance shown under the explanation, if any.
    var caption: String? {
        switch self {
        case .fullDiskAccess:
            String(localized: "若系统设置停在「隐私与安全」，请点「完全磁盘访问权限」。允许后需要重新打开清晏才生效。")
        case .accessibility:
            ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
                ? String(localized: "在 macOS 27 的系统设置中，这一项名为「系统与App保护覆盖」。") : nil
        case .inputMonitoring:
            nil
        }
    }

    var settingsURL: URL {
        let anchor =
            switch self {
            case .fullDiskAccess: "Privacy_AllFiles"
            case .accessibility: "Privacy_Accessibility"
            case .inputMonitoring: "Privacy_ListenEvent"
            }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }

    /// Opens System Settings, using the matching privacy anchor. Only call from a user action.
    ///
    /// Halcyon never requests these permissions, so it may be missing from the pane's list; while
    /// the permission is not known to be granted, Halcyon is also selected in Finder so it can be
    /// dragged into the list.
    @MainActor
    func openSettings(reader: SystemPermissionReader = .live) {
        let app = Bundle.main.bundleURL
        if reader.status(self) != .granted, app.pathExtension == "app" {
            NSWorkspace.shared.activateFileViewerSelecting([app])
        }
        NSWorkspace.shared.open(settingsURL)
    }
}

/// What Halcyon could find out about one permission. A state that cannot be read stays `unknown`;
/// it is never reported as either allowed or not allowed.
enum SystemPermissionStatus: Equatable {
    case granted, notGranted, unknown

    var title: String {
        switch self {
        case .granted: String(localized: "已允许")
        case .notGranted: String(localized: "未允许")
        case .unknown: String(localized: "无法判断")
        }
    }

    var color: Color {
        switch self {
        case .granted: DesignTokens.Colors.statusNormal
        case .notGranted, .unknown: DesignTokens.Colors.textTertiary
        }
    }

    /// Full Disk Access has no query API. Opening, without reading, a file that only Full Disk
    /// Access unlocks tells it apart: the open succeeds with access and fails with `EPERM` without
    /// it. Any other failure says nothing about the permission.
    static func fullDiskAccess(openError: Int32) -> Self {
        switch openError {
        case 0: .granted
        case EPERM: .notGranted
        default: .unknown
        }
    }
}

/// Reads permission states without ever raising a system prompt.
struct SystemPermissionReader: Sendable {
    var status: @MainActor @Sendable (SystemPermission) -> SystemPermissionStatus

    static let live = SystemPermissionReader { permission in
        switch permission {
        case .fullDiskAccess: SystemPermissionStatus.fullDiskAccess(openError: probeFullDiskAccess())
        // Neither call prompts; `AXIsProcessTrustedWithOptions` and `CGRequest…` would.
        case .accessibility: AXIsProcessTrusted() ? .granted : .notGranted
        case .inputMonitoring: CGPreflightListenEventAccess() ? .granted : .notGranted
        }
    }

    /// Try the system TCC database first. macOS 27 no longer has a per-user TCC database;
    /// older systems can still use it, and Safari bookmarks are the last candidate.
    private static let fullDiskAccessProbePaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db").path,
            home.appendingPathComponent("Library/Safari/Bookmarks.plist").path,
        ]
    }()

    /// Open without reading, and skip only missing paths. The first other result decides.
    static func probeFullDiskAccess(paths: [String] = fullDiskAccessProbePaths) -> Int32 {
        for path in paths {
            let descriptor = open(path, O_RDONLY | O_CLOEXEC)
            if descriptor >= 0 {
                close(descriptor)
                return 0
            }

            let openError = errno
            if openError != ENOENT && openError != ENOTDIR { return openError }
        }
        return ENOENT
    }
}

private struct SystemPermissionReaderKey: EnvironmentKey {
    static var defaultValue: SystemPermissionReader { .live }
}

extension EnvironmentValues {
    var systemPermissionReader: SystemPermissionReader {
        get { self[SystemPermissionReaderKey.self] }
        set { self[SystemPermissionReaderKey.self] = newValue }
    }
}

/// The states shown on screen. Nothing is read until a view asks, so launching Halcyon reads none.
@MainActor
final class SystemPermissionStates: ObservableObject {
    @Published private(set) var statuses: [SystemPermission: SystemPermissionStatus] = [:]

    func status(of permission: SystemPermission) -> SystemPermissionStatus {
        statuses[permission] ?? .unknown
    }

    func refresh(using reader: SystemPermissionReader) {
        var next: [SystemPermission: SystemPermissionStatus] = [:]
        for permission in SystemPermission.allCases { next[permission] = reader.status(permission) }
        if next != statuses { statuses = next }
    }
}
