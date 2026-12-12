import HalcyonUI
import SwiftUI

/// 搜索帮助内容；支持快捷键聚焦，并在有内容时提供清除操作。
struct HelpSearchField: View {
    @Binding var query: String
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)

        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)

            TextField("", text: $query, prompt: Text("搜索帮助"))
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityLabel("搜索帮助")

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            } else if !focused {
                Text(verbatim: "⌘F")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .frame(
            minWidth: 240, idealWidth: 300, maxWidth: 360,
            minHeight: 32, maxHeight: 32
        )
        .background(DesignTokens.Colors.surfaceRaised, in: shape)
        .overlay {
            shape.strokeBorder(
                DesignTokens.Colors.accentFill.opacity(focused ? 0.7 : 0),
                lineWidth: 1
            )
        }
        .background {
            Button {
                focused = true
            } label: {
                EmptyView()
            }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .onExitCommand {
            if focused {
                query = ""
            }
        }
    }
}
