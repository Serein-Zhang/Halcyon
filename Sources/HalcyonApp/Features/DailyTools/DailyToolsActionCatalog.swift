import Foundation
import HalcyonCore
import HalcyonPlatform

/// How the instant actions are grouped on the page and in the menu-bar quick menu.
enum DailyToolsActionGroup: CaseIterable, Identifiable {
    case screen, clipboard, applications

    var id: Self { self }

    var title: String {
        switch self {
        case .screen: String(localized: "屏幕")
        case .clipboard: String(localized: "剪贴板与取色")
        case .applications: String(localized: "应用与磁盘")
        }
    }

    /// Listed actions only; `undoClipboardChange` appears next to a clipboard result instead.
    var actions: [DailyToolAction] {
        switch self {
        case .screen: [.sleepDisplay, .lockScreen, .startScreenSaver]
        case .clipboard: [.pickColor, .plainTextClipboard, .recognizeClipboardText, .clearClipboard]
        case .applications: [.quitApplications, .ejectExternalDisks]
        }
    }
}

extension DailyToolAction {
    var title: String {
        switch self {
        case .sleepDisplay: String(localized: "显示器睡眠")
        case .lockScreen: String(localized: "锁定屏幕")
        case .startScreenSaver: String(localized: "启动屏幕保护程序")
        case .pickColor: String(localized: "屏幕取色")
        case .plainTextClipboard: String(localized: "剪贴板转纯文本")
        case .recognizeClipboardText: String(localized: "识别图片中的文字")
        case .clearClipboard: String(localized: "清空剪贴板")
        case .undoClipboardChange: String(localized: "撤销剪贴板改动")
        case .quitApplications: String(localized: "退出全部应用")
        case .ejectExternalDisks: String(localized: "推出磁盘")
        }
    }

    var detail: String {
        switch self {
        case .sleepDisplay: String(localized: "让显示器进入睡眠。")
        case .lockScreen: String(localized: "立即锁定屏幕。")
        case .startScreenSaver: String(localized: "立即启动屏幕保护程序。")
        case .pickColor:
            String(localized: "用放大镜点选屏幕上任意一点，色值以 #RRGGBB（sRGB）复制到剪贴板；按 Esc 取消。")
        case .plainTextClipboard:
            String(localized: "去掉剪贴板文字的字体、颜色和链接等格式，只留文字，粘贴时不再带格式。")
        case .recognizeClipboardText:
            String(localized: "识别剪贴板里的图片或拷贝的图片文件中的中英文文字，并把文字复制到剪贴板；在本机完成，不上传。")
        case .clearClipboard: String(localized: "清除剪贴板内容，例如拷贝过密码之后。")
        case .undoClipboardChange: String(localized: "恢复上一次剪贴板操作之前的内容。")
        case .quitApplications:
            String(localized: "请求确认列表中的应用正常退出；是否提示保存未保存内容取决于应用，不会强制退出。")
        case .ejectExternalDisks: String(localized: "正常推出外置磁盘和 /Volumes 下已挂载的磁盘映像，不强制推出。")
        }
    }

    var symbol: String {
        switch self {
        case .sleepDisplay: "display"
        case .lockScreen: "lock"
        case .startScreenSaver: "sparkles.tv"
        case .pickColor: "eyedropper"
        case .plainTextClipboard: "textformat"
        case .recognizeClipboardText: "text.viewfinder"
        case .clearClipboard: "clipboard"
        case .undoClipboardChange: "arrow.uturn.backward"
        case .quitApplications: "xmark.app"
        case .ejectExternalDisks: "eject"
        }
    }

    /// Actions with a wide or hard-to-reverse effect ask first on every surface.
    var needsConfirmation: Bool {
        self == .quitApplications || self == .ejectExternalDisks
    }
}

/// Small persisted choices shared by the page and the menu-bar quick menu.
enum DailyToolsPreferences {
    static let keyboardCleaningSecondsKey = "dailyTools.keyboardCleaningSeconds"

    /// The last chosen keyboard-cleaning length, always within `KeyboardCleaningDuration`.
    static func keyboardCleaningSeconds(in defaults: UserDefaults = .standard) -> TimeInterval {
        let stored = defaults.double(forKey: keyboardCleaningSecondsKey)
        return stored > 0 ? KeyboardCleaningDuration.clamped(stored) : KeyboardCleaningDuration.standard
    }

    /// "30 秒", "1 分钟", "1 分 30 秒".
    static func durationTitle(seconds: TimeInterval) -> String {
        let total = Int(KeyboardCleaningDuration.clamped(seconds))
        let minutes = total / 60
        let rest = total % 60
        if minutes == 0 { return String(localized: "\(rest) 秒") }
        if rest == 0 { return String(localized: "\(minutes) 分钟") }
        return String(localized: "\(minutes) 分 \(rest) 秒")
    }
}
