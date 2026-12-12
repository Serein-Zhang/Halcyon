import AppKit
import HalcyonUI
import SwiftUI

struct ExtensionFailureDetail: View {
    let reason: String

    @State private var isExpanded = false
    @State private var isCopied = false

    // Six 12 pt monospaced lines hold roughly 300 characters at the narrowest card width, so longer
    // text may wrap past the limit even without explicit line breaks.
    private var showsExpansionButton: Bool {
        guard reason.count <= 300 else { return true }
        return reason.reduce(into: 1) { lineCount, character in
            if character == "\n" {
                lineCount += 1
            }
        } > 6
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text(verbatim: reason)
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(isExpanded ? nil : 6)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: DesignTokens.Spacing.x3) {
                if showsExpansionButton {
                    Button {
                        isExpanded.toggle()
                    } label: {
                        if isExpanded { Text("收起") } else { Text("展开全部") }
                    }
                    .buttonStyle(QuietButtonStyle())
                    .controlSize(.small)
                    .accessibilityLabel(isExpanded ? Text("收起错误详情") : Text("展开全部错误详情"))
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(reason, forType: .string)
                    isCopied = true
                } label: {
                    if isCopied {
                        Label("已拷贝", systemImage: "checkmark")
                    } else {
                        Label("拷贝", systemImage: "doc.on.doc")
                    }
                }
                .buttonStyle(QuietButtonStyle())
                .controlSize(.small)
                .accessibilityLabel(isCopied ? Text("已拷贝错误详情") : Text("拷贝错误详情"))
            }
        }
        .onChange(of: reason) { _ in
            isCopied = false
            isExpanded = false
        }
    }
}
