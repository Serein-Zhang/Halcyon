import Carbon.HIToolbox
import Foundation

enum HotkeyAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case showMainWindow
    case togglePanel
    case automatic
    case fullSpeed
    case toggleLastMode
    case toggleKeepAwake

    var id: String { rawValue }

    var title: String {
        switch self {
        case .showMainWindow: String(localized: "显示主窗口")
        case .togglePanel: String(localized: "打开或关闭菜单栏面板")
        case .automatic: String(localized: "切换到系统自动")
        case .fullSpeed: String(localized: "切换到全速模式")
        case .toggleLastMode: String(localized: "自动与上次手动模式切换")
        case .toggleKeepAwake: String(localized: "开始或停止保持唤醒")
        }
    }

    var carbonID: UInt32 {
        switch self {
        case .showMainWindow: 6
        case .togglePanel: 1
        case .automatic: 2
        case .fullSpeed: 3
        case .toggleLastMode: 4
        case .toggleKeepAwake: 5
        }
    }
}

/// Carbon virtual key codes and modifiers are independent of the displayed keyboard label.
struct HotkeyIdentity: Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
}

struct HotkeyShortcut: Codable, Equatable, Sendable {
    static let command = UInt32(cmdKey)
    static let option = UInt32(optionKey)
    static let control = UInt32(controlKey)
    static let shift = UInt32(shiftKey)
    static let supportedModifiers = command | option | control | shift

    let keyCode: UInt32
    let modifiers: UInt32
    /// The character observed while recording, for keyboard layouts other than US English.
    let keyLabel: String?

    init(keyCode: UInt32, modifiers: UInt32, keyLabel: String? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    var identity: HotkeyIdentity { HotkeyIdentity(keyCode: keyCode, modifiers: modifiers) }

    var isValid: Bool {
        keyCode <= 127 && !(54...63).contains(keyCode)
            && modifiers & ~Self.supportedModifiers == 0
            // Shift alone would intercept ordinary capital letters in every application.
            && modifiers & (Self.command | Self.option | Self.control) != 0
            && (keyLabel?.count ?? 0) <= 16
    }

    private var keyName: String {
        switch keyCode {
        case 36: "↩"
        case 48: "⇥"
        case 49: String(localized: "空格")
        case 51: "⌫"
        case 53: "Esc"
        case 76: "⌤"
        case 115: "↖"
        case 116: "⇞"
        case 117: "⌦"
        case 119: "↘"
        case 121: "⇟"
        case 123: "←"
        case 124: "→"
        case 125: "↓"
        case 126: "↑"
        case 122: "F1"
        case 120: "F2"
        case 99: "F3"
        case 118: "F4"
        case 96: "F5"
        case 97: "F6"
        case 98: "F7"
        case 100: "F8"
        case 101: "F9"
        case 109: "F10"
        case 103: "F11"
        case 111: "F12"
        case 105: "F13"
        case 107: "F14"
        case 113: "F15"
        case 106: "F16"
        case 64: "F17"
        case 79: "F18"
        case 80: "F19"
        case 90: "F20"
        default:
            if let keyLabel, !keyLabel.isEmpty { keyLabel.uppercased() }
            else { String(localized: "按键 \(String(keyCode))") }
        }
    }

    var displayName: String {
        var name = ""
        if modifiers & Self.control != 0 { name += "⌃" }
        if modifiers & Self.option != 0 { name += "⌥" }
        if modifiers & Self.shift != 0 { name += "⇧" }
        if modifiers & Self.command != 0 { name += "⌘" }
        return name + keyName
    }

    var accessibilityDescription: String {
        var parts: [String] = []
        if modifiers & Self.control != 0 { parts.append(String(localized: "Control")) }
        if modifiers & Self.option != 0 { parts.append(String(localized: "Option")) }
        if modifiers & Self.shift != 0 { parts.append(String(localized: "Shift")) }
        if modifiers & Self.command != 0 { parts.append(String(localized: "Command")) }
        parts.append(keyName)
        return parts.joined(separator: " + ")
    }
}

enum HotkeysError: Error, Equatable {
    case invalidShortcut
    case duplicate(HotkeyAction)
    case unreadable
    case writeNotAccepted
}

/// No binding is installed unless the user explicitly records one.
struct HotkeysConfiguration: Codable, Equatable, Sendable {
    private var bindings: [String: HotkeyShortcut] = [:]

    init() {}

    subscript(action: HotkeyAction) -> HotkeyShortcut? { bindings[action.rawValue] }

    mutating func set(_ shortcut: HotkeyShortcut?, for action: HotkeyAction) throws {
        if let shortcut {
            guard shortcut.isValid else { throw HotkeysError.invalidShortcut }
            if let conflict = HotkeyAction.allCases.first(where: {
                $0 != action && bindings[$0.rawValue]?.identity == shortcut.identity
            }) {
                throw HotkeysError.duplicate(conflict)
            }
        }
        bindings[action.rawValue] = shortcut
    }

    func validate() throws {
        var identities: Set<HotkeyIdentity> = []
        for (name, shortcut) in bindings {
            guard HotkeyAction(rawValue: name) != nil, shortcut.isValid,
                identities.insert(shortcut.identity).inserted
            else { throw HotkeysError.unreadable }
        }
    }

    func registrableBindings(dailyToolsEnabled: Bool) -> [(HotkeyAction, HotkeyShortcut)] {
        HotkeyAction.allCases.compactMap { action in
            guard dailyToolsEnabled || action != .toggleKeepAwake,
                let shortcut = self[action]
            else { return nil }
            return (action, shortcut)
        }
    }
}

extension Notification.Name {
    static let hotkeysConfigurationDidChange = Notification.Name("halcyon.hotkeys.configurationDidChange")
}

struct HotkeysStore {
    static let storageKey = "halcyon.hotkeys.configuration"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() throws -> HotkeysConfiguration {
        guard let stored = defaults.object(forKey: Self.storageKey) else {
            return HotkeysConfiguration()
        }
        guard let data = stored as? Data,
            let configuration = try? JSONDecoder().decode(HotkeysConfiguration.self, from: data),
            (try? configuration.validate()) != nil
        else { throw HotkeysError.unreadable }
        return configuration
    }

    func write(_ configuration: HotkeysConfiguration) throws {
        // Never replace an unreadable or newer saved format without an explicit reset.
        _ = try load()
        try configuration.validate()
        let data = try JSONEncoder().encode(configuration)
        defaults.set(data, forKey: Self.storageKey)
        guard defaults.data(forKey: Self.storageKey) == data else {
            throw HotkeysError.writeNotAccepted
        }
        NotificationCenter.default.post(name: .hotkeysConfigurationDidChange, object: defaults)
    }

    /// Used only after the user confirms removal of an unreadable configuration.
    func removeUnreadable() throws {
        do {
            _ = try load()
            throw HotkeysError.writeNotAccepted
        } catch HotkeysError.unreadable {
            defaults.removeObject(forKey: Self.storageKey)
            guard defaults.object(forKey: Self.storageKey) == nil else {
                throw HotkeysError.writeNotAccepted
            }
            NotificationCenter.default.post(name: .hotkeysConfigurationDidChange, object: defaults)
        }
    }
}
