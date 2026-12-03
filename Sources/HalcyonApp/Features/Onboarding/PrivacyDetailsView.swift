import HalcyonUI
import SwiftUI

/// The in-app copy mirrors PRIVACY.md; links are opened only on explicit user action.
struct PrivacyDetailsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
                Text("隐私说明")
                    .font(DesignTokens.TypeSize.pageTitleFont)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("清晏不收集或上传硬件读数、许可证或个人资料，不包含分析或广告跟踪。")
                        .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("本地保存")
                        } icon: {
                            Image(systemName: "internaldrive").foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .accessibilityAddTraits(.isHeader)
                        Group {
                            Text("温度单位、采样与历史长度、图表范围、菜单栏显示、快捷键、传感器收藏和提醒、引导状态、窗口位置，以及风扇模式、预设、曲线和自动规则保存在本机偏好设置中。更新检查选择也保存在偏好设置中；登录启动状态由 macOS 管理。")
                            Text("清晏的离线许可证文本（可能包含持有人姓名和邮箱）及试用记录保存在本机钥匙串。诊断和错误可能写入本机系统日志。")
                            Text("采样通常只留在内存中。默认关闭的长期历史仅在你开启后把汇总读数保存在本机；可在「设置 › 温度与历史」中停止保存或将已有历史移入废纸篓。启用小组件时，最近的读数、模式摘要和短期温度历史另存于本机共享容器。主动导出的 CSV 写入你选择的位置。")
                            Text("日常工具只在内存中保留剪贴板的撤销备份，最多 2 分钟；标为隐藏或临时的内容不备份。备份不会写入文件或日志。键盘清洁时长和临时隐藏桌面项目的恢复记录保存在本机偏好设置中。")
                            Text("高温降载和调暗使用本地恢复记录，可能包含进程 ID、用户 ID、进程启动时间、显示器标识和亮度，不包含应用名称；尚未恢复的记录可能留待下次重试。")
                        }
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Label {
                            Text("联网")
                        } icon: {
                            Image(systemName: "network").foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .accessibilityAddTraits(.isHeader)
                        Text("清晏仅在当前应用包配置有效 HTTPS 更新源时通过 Sparkle 检查更新；更新源及其重定向的下载地址会收到连接所需的信息，例如 IP 地址和请求头。未配置更新源时不会启动 Sparkle 或发出更新请求。自动检查可在设置中关闭；若启用自动下载，发现更新后还会下载安装包。点击帮助页或「关于」中的 GitHub 链接（反馈、发布页、源代码与作者主页）会在浏览器中打开相应网页。")
                            .font(DesignTokens.TypeSize.bodyFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                .lineSpacing(5)
                .textSelection(.enabled)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            HairlineDivider()
            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 560, height: 480)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
    }
}
