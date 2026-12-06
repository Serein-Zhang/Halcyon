import HalcyonCore
import HalcyonUI
import SwiftUI

struct HelperSection: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController

    var body: some View {
        HelperCard(
            helper: state.helper,
            busy: state.isBusy || state.helper == .installing,
            message: state.message,
            install: { state.installRequest = InstallRequest(mode: state.mode) },
            openLoginItems: { launchAtLogin.openLoginItemsSettings() },
            uninstall: { Task { await state.uninstallHelper() } })
    }
}

struct HelperCard: View {
    private let helper: HelperAvailability
    private let busy: Bool
    private let message: String?
    private let install: () -> Void
    private let openLoginItems: () -> Void
    private let uninstall: () -> Void
    @State private var confirmingUninstall = false

    init(
        helper: HelperAvailability, busy: Bool, message: String?,
        install: @escaping () -> Void,
        openLoginItems: @escaping () -> Void,
        uninstall: @escaping () -> Void
    ) {
        self.helper = helper
        self.busy = busy
        self.message = message
        self.install = install
        self.openLoginItems = openLoginItems
        self.uninstall = uninstall
    }

    var body: some View {
        let (title, color) = status
        SettingsCard(
            String(localized: "后台助手"), symbol: "lock.shield",
            note: String(localized: "以管理员身份运行，只负责切换风扇模式；监测不需要它。")
        ) {
            StatusCapsule(title: title, color: color)
                .animation(DesignTokens.Motion.standard, value: helper)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("状态")
                .accessibilityValue(title)
        } content: {
            switch helper {
            case .checking:
                SettingsRow(String(localized: "正在检查后台助手")) {
                    BusyIndicator(label: String(localized: "正在检查后台助手"))
                }
            case .installing:
                SettingsRow(
                    String(localized: "正在安装后台助手"),
                    detail: String(localized: "请在系统弹出的窗口中输入管理员密码。")
                ) {
                    BusyIndicator(label: String(localized: "正在安装后台助手"))
                }
            case .notInstalled:
                SettingsRow(
                    String(localized: "安装后台助手"),
                    detail: String(localized: "需要输入一次管理员密码；之后切换风扇模式不再询问。")
                ) {
                    Button("安装…", action: install)
                        .buttonStyle(PrimaryButtonStyle())
                        .fixedSize()
                        .disabled(busy)
                }
            case .outdated:
                SettingsRow(
                    String(localized: "更新后台助手"),
                    detail: String(localized: "清晏已更新，助手也需要同步更新；需要管理员密码。")
                ) {
                    Button("更新…", action: install)
                        .buttonStyle(PrimaryButtonStyle())
                        .fixedSize()
                        .disabled(busy)
                }
                SettingsDivider()
                uninstallRow
            case .unreachable:
                unreachableRow
                SettingsDivider()
                uninstallRow
            case .ready:
                SettingsRow(
                    String(localized: "重新安装"),
                    detail: String(localized: "助手工作正常时无需重新安装；需要管理员密码。")
                ) {
                    Button("重新安装…", action: install)
                        .buttonStyle(SoftButtonStyle())
                        .fixedSize()
                        .disabled(busy)
                }
                SettingsDivider()
                uninstallRow
            }
            if busy && helper != .installing && helper != .checking {
                SettingsMessage(
                    String(localized: "风扇控制正在执行操作，完成后才能管理后台助手。"),
                    tint: DesignTokens.Colors.textSecondary, symbol: "hourglass")
            }
            if let message, !message.isEmpty {
                SettingsMessage(message, tint: DesignTokens.Colors.textSecondary, symbol: "info.circle.fill")
            }
        }
        .controlSize(.small)
        .confirmationDialog("卸载后台助手？", isPresented: $confirmingUninstall, titleVisibility: .visible) {
            Button("卸载…", role: .destructive, action: uninstall)
                .controlSize(.small)
                .disabled(busy)
        } message: {
            Text("风扇会交回系统自动；之后切换到非自动模式需要重新安装并输入密码。")
        }
    }

    private var unreachableRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                unreachableDescription
                    .frame(minWidth: 280, maxWidth: .infinity, alignment: .leading)
                unreachableActions
            }
            VStack(alignment: .leading, spacing: 8) {
                unreachableDescription
                    .frame(maxWidth: .infinity, alignment: .leading)
                unreachableActions
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }

    private var unreachableDescription: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(String(localized: "助手没有响应"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityHidden(true)
            Text(
                String(
                    localized: "可在「系统设置 › 通用 › 登录项」中确认已允许清晏的后台项目，或重新安装（需要管理员密码）。"
                )
            )
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var unreachableActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                openLoginItemsButton
                reinstallButton
            }
            .fixedSize()
            VStack(alignment: .leading, spacing: 8) {
                openLoginItemsButton
                reinstallButton
            }
        }
        .disabled(busy)
    }

    private var openLoginItemsButton: some View {
        Button("打开登录项设置", action: openLoginItems)
            .buttonStyle(SoftButtonStyle())
            .fixedSize()
    }

    private var reinstallButton: some View {
        Button("重新安装…", action: install)
            .buttonStyle(PrimaryButtonStyle())
            .fixedSize()
    }

    private var uninstallRow: some View {
        SettingsRow(
            String(localized: "卸载后台助手"),
            detail: String(localized: "风扇会先交回系统自动；需要管理员密码。")
        ) {
            Button("卸载…", role: .destructive) { confirmingUninstall = true }
                .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
                .fixedSize()
                .disabled(busy)
        }
    }

    private var status: (String, Color) {
        switch helper {
        case .checking: (String(localized: "正在检查…"), DesignTokens.Colors.textTertiary)
        case .notInstalled: (String(localized: "未安装"), DesignTokens.Colors.textTertiary)
        case .outdated: (String(localized: "需要更新"), DesignTokens.Colors.statusAttention)
        case .unreachable: (String(localized: "无法连接"), DesignTokens.Colors.statusCritical)
        case .ready: (String(localized: "运行中"), DesignTokens.Colors.textSecondary)
        case .installing: (String(localized: "正在安装…"), DesignTokens.Colors.accentText)
        }
    }
}
