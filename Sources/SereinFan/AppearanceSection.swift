import AppKit
import HalcyonCore
import HalcyonUI
import SwiftUI

struct AppearanceSection: View {
    @AppStorage(SettingsKey.appearanceMode) private var mode = AppAppearanceMode.system

    var body: some View {
        SettingsCard(
            String(localized: "外观"), symbol: "circle.lefthalf.filled",
            note: String(localized: "图表颜色区分类别，温度与状态颜色表达读数含义。")
        ) {
            SettingsRow(String(localized: "外观")) {
                Picker("外观", selection: $mode) {
                    ForEach(AppAppearanceMode.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 160)
            }
        }
        .onChange(of: mode) { NSApp.appearance = $0.nsAppearance }
    }
}

extension AppAppearanceMode {
    /// nil follows the system appearance.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    static func saved(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: SettingsKey.appearanceMode).flatMap(Self.init(rawValue:)) ?? .system
    }
}
