import Foundation
import HalcyonUI
import SwiftUI

enum LicenseDocument: String, CaseIterable, Identifiable, Sendable {
    case halcyon
    case thirdPartyIndex
    case sparkle

    var id: Self { self }

    var fileName: String {
        switch self {
        case .halcyon: return "LICENSE"
        case .thirdPartyIndex: return "THIRD_PARTY_NOTICES.md"
        case .sparkle: return "Sparkle-LICENSE.txt"
        }
    }

    var title: String {
        switch self {
        case .halcyon: return String(localized: "清晏 · MIT")
        case .thirdPartyIndex: return String(localized: "第三方索引")
        case .sparkle: return String(localized: "Sparkle 与随附组件")
        }
    }

    var summary: String {
        switch self {
        case .halcyon: return String(localized: "清晏本身的许可证原文。")
        case .thirdPartyIndex: return String(localized: "随应用分发的组件与仅作参考的来源，含版本、来源与许可证。")
        case .sparkle: return String(localized: "Sparkle 上游许可证原文，含 bsdiff、sais-lite、Ed25519 等随附组件的声明。")
        }
    }

    var isMarkdown: Bool { self == .thirdPartyIndex }
}

enum LicenseDocumentContent: Equatable, Sendable {
    case text(String)
    case missing
    case empty
    case unreadable
}

struct LicenseDocumentLoader: Sendable {
    static let maximumByteCount = 512 * 1024

    let resourceDirectory: URL?

    init(resourceDirectory: URL? = Bundle.main.resourceURL) {
        self.resourceDirectory = resourceDirectory
    }

    func load(_ document: LicenseDocument) -> LicenseDocumentContent {
        guard let resourceDirectory else { return .missing }

        let url = resourceDirectory
            .appendingPathComponent(document.fileName, isDirectory: false)
            .resolvingSymlinksInPath()

        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        } catch {
            return .missing
        }

        guard values.isRegularFile == true, let fileSize = values.fileSize else {
            return .missing
        }
        guard fileSize <= Self.maximumByteCount else { return .unreadable }

        do {
            return Self.decode(try Data(contentsOf: url))
        } catch {
            return .unreadable
        }
    }

    static func decode(_ data: Data) -> LicenseDocumentContent {
        guard data.count <= maximumByteCount,
              var text = String(data: data, encoding: .utf8)
        else {
            return .unreadable
        }

        if text.first == "\u{FEFF}" {
            text.removeFirst()
        }
        text = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let containsForbiddenScalar = text.unicodeScalars.contains { scalar in
            scalar.value == 0xFFFD
                || scalar.value == 0
                || ((1...0x1F).contains(scalar.value) && scalar.value != 0x09 && scalar.value != 0x0A)
        }
        guard !containsForbiddenScalar else { return .unreadable }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }

        if let lastNonWhitespace = text.rangeOfCharacter(
            from: .whitespacesAndNewlines.inverted,
            options: .backwards)
        {
            text = String(text[..<lastNonWhitespace.upperBound])
        }
        return .text(text)
    }
}

enum NoticeBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case table(header: [String], rows: [[String]])
}

enum NoticeMarkdown {
    static func blocks(from text: String) -> [NoticeBlock] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [NoticeBlock] = []
        var lineIndex = 0

        while lineIndex < lines.count {
            let line = lines[lineIndex]
            if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lineIndex += 1
                continue
            }

            if let parsed = heading(in: line) {
                blocks.append(.heading(level: parsed.level, text: parsed.text))
                lineIndex += 1
                continue
            }

            if isTableLine(line) {
                var tableLines: [String] = []
                while lineIndex < lines.count, isTableLine(lines[lineIndex]) {
                    tableLines.append(lines[lineIndex])
                    lineIndex += 1
                }

                guard let firstLine = tableLines.first else { continue }
                let header = cells(from: firstLine)
                var rows = tableLines.dropFirst().map { cells(from: $0) }
                if let separator = rows.first, isTableSeparator(separator) {
                    rows.removeFirst()
                }
                let normalizedRows = rows.map { row in
                    var normalized = Array(row.prefix(header.count))
                    if normalized.count < header.count {
                        normalized.append(contentsOf: repeatElement("", count: header.count - normalized.count))
                    }
                    return normalized
                }
                blocks.append(.table(header: header, rows: normalizedRows))
                continue
            }

            var paragraphLines: [String] = []
            while lineIndex < lines.count {
                let candidate = lines[lineIndex]
                if candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || heading(in: candidate) != nil
                    || isTableLine(candidate)
                {
                    break
                }
                paragraphLines.append(candidate.trimmingCharacters(in: .whitespacesAndNewlines))
                lineIndex += 1
            }
            if !paragraphLines.isEmpty {
                blocks.append(.paragraph(paragraphLines.joined(separator: "\n")))
            }
        }

        return blocks
    }

    static func cells(from line: String) -> [String] {
        var characters = Array(line.trimmingCharacters(in: .whitespacesAndNewlines))
        if characters.first == "|" {
            characters.removeFirst()
        }
        if characters.last == "|" {
            var precedingBackslashes = 0
            var index = characters.count - 2
            while index >= 0, characters[index] == "\\" {
                precedingBackslashes += 1
                index -= 1
            }
            if precedingBackslashes.isMultiple(of: 2) {
                characters.removeLast()
            }
        }

        var result: [String] = []
        var cell = ""
        var escaped = false
        for character in characters {
            if character == "|" {
                if escaped {
                    cell.removeLast()
                    cell.append("|")
                    escaped = false
                } else {
                    result.append(cell.trimmingCharacters(in: .whitespacesAndNewlines))
                    cell = ""
                }
            } else {
                cell.append(character)
                if character == "\\" {
                    escaped.toggle()
                } else {
                    escaped = false
                }
            }
        }
        result.append(cell.trimmingCharacters(in: .whitespacesAndNewlines))
        return result
    }

    static func inlineText(_ source: String) -> AttributedString {
        let attributed: AttributedString
        do {
            attributed = try AttributedString(
                markdown: source,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        } catch {
            attributed = AttributedString(source)
        }

        var result = AttributedString()
        for (url, range) in attributed.runs[\.link] {
            var segment = AttributedString(attributed[range])
            segment.link = nil
            result.append(segment)

            if let url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https",
               url.absoluteString != String(segment.characters)
            {
                result.append(AttributedString(" (\(url.absoluteString))"))
            }
        }
        return result
    }

    private static func heading(in line: String) -> (level: Int, text: String)? {
        let unindented = String(line.drop(while: { $0 == " " }))
        let characters = Array(unindented)
        var level = 0
        while level < characters.count, level < 6, characters[level] == "#" {
            level += 1
        }
        guard (1...6).contains(level), level < characters.count, characters[level] == " " else {
            return nil
        }
        let text = String(characters.dropFirst(level + 1))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (level, text)
    }

    private static func isTableLine(_ line: String) -> Bool {
        line.drop(while: { $0 == " " }).first == "|"
    }

    private static func isTableSeparator(_ cells: [String]) -> Bool {
        !cells.isEmpty && cells.allSatisfy { cell in
            !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }
}

private struct LoadedLicenseDocument: Sendable {
    let content: LicenseDocumentContent
    let blocks: [NoticeBlock]
}

struct LicenseNoticesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selection: LicenseDocument
    @State private var loaded: [LicenseDocument: LoadedLicenseDocument] = [:]

    private let loader: LicenseDocumentLoader

    init(
        initialDocument: LicenseDocument = .halcyon,
        loader: LicenseDocumentLoader = LicenseDocumentLoader())
    {
        _selection = State(initialValue: initialDocument)
        self.loader = loader
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "doc.text")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
                Text("开源许可与第三方声明")
                    .font(DesignTokens.TypeSize.pageTitleFont)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 16)

            VStack(alignment: .leading, spacing: 8) {
                SegmentedControl(
                    String(localized: "文档"),
                    options: LicenseDocument.allCases.map { .init($0.title, value: $0) },
                    selection: $selection)

                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(selection.summary)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: selection.fileName)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize()
                        .layoutPriority(1)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            ZStack {
                if let document = loaded[selection] {
                    switch document.content {
                    case .text(let text):
                        ScrollView {
                            textContent(text, blocks: document.blocks, isMarkdown: selection.isMarkdown)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                        }
                        .id(selection)
                    case .missing:
                        unavailableState {
                            missingContent(fileName: selection.fileName)
                        }
                    case .empty:
                        unavailableState {
                            unavailableContent(
                                symbol: "doc",
                                title: String(localized: "\(selection.fileName) 是空文件"),
                                description: String(localized: "应用包内的这个文件没有内容。可在项目主页查看同名文件。"))
                        }
                    case .unreadable:
                        unavailableState {
                            unavailableContent(
                                symbol: "exclamationmark.triangle",
                                title: String(localized: "无法读取 \(selection.fileName)"),
                                description: String(localized: "文件过大、无法打开，或不是有效的 UTF-8 文本。为避免显示乱码，这里不显示其内容。"))
                        }
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("正在读取"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DesignTokens.Colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
                    .stroke(DesignTokens.Colors.hairline, lineWidth: 1)
            }
            .padding(.horizontal, 24)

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
        .frame(width: 640, height: 520)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
        .task {
            guard loaded.isEmpty else { return }
            let loader = self.loader
            loaded = await Task.detached(priority: .userInitiated) {
                var documents: [LicenseDocument: LoadedLicenseDocument] = [:]
                for document in LicenseDocument.allCases {
                    let content = loader.load(document)
                    let blocks: [NoticeBlock]
                    if document.isMarkdown, case .text(let text) = content {
                        blocks = NoticeMarkdown.blocks(from: text)
                    } else {
                        blocks = []
                    }
                    documents[document] = LoadedLicenseDocument(content: content, blocks: blocks)
                }
                return documents
            }.value
        }
        .onExitCommand { dismiss() }
    }

    @ViewBuilder
    private func textContent(_ text: String, blocks: [NoticeBlock], isMarkdown: Bool) -> some View {
        if isMarkdown {
            markdownContent(blocks)
        } else {
            Text(verbatim: text)
                .font(.system(size: 11.5, design: .monospaced))
                .lineSpacing(3)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        }
    }

    private func unavailableState<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func markdownContent(_ blocks: [NoticeBlock]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let text):
                    Text(NoticeMarkdown.inlineText(text))
                        .font(level == 1 ? .system(size: 17, weight: .semibold) : DesignTokens.TypeSize.cardTitleFont)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 6)
                case .paragraph(let text):
                    Text(NoticeMarkdown.inlineText(text))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineSpacing(4)
                case .table(let header, let rows):
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                            VStack(alignment: .leading, spacing: 10) {
                                if index > 0 {
                                    HairlineDivider()
                                }
                                tableRow(row, header: header)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tableRow(_ row: [String], header: [String]) -> some View {
        let title = row.first.map { $0.isEmpty ? "—" : $0 } ?? "—"
        return VStack(alignment: .leading, spacing: 4) {
            Text(NoticeMarkdown.inlineText(title))
                .font(DesignTokens.TypeSize.bodyFont.weight(.semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            ForEach(Array(row.enumerated().dropFirst()), id: \.offset) { column, value in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if header.indices.contains(column), !header[column].isEmpty {
                        Text(verbatim: header[column])
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .frame(width: 72, alignment: .leading)
                    }
                    Text(NoticeMarkdown.inlineText(value.isEmpty ? "—" : value))
                        .font(.system(size: 12))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func missingContent(fileName: String) -> some View {
        VStack(spacing: 10) {
            VStack(spacing: 10) {
                Image(systemName: "questionmark.folder")
                    .font(.system(size: 24))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                Text(String(localized: "应用包中没有 \(fileName)"))
                    .font(DesignTokens.TypeSize.cardTitleFont)
                Text(String(localized: "这通常是开发构建或应用包不完整。清晏不会联网补取；可在项目主页查看同名文件。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)

            Link(String(localized: "在 GitHub 查看源代码"), destination: HelpLinks.repository)
                .buttonStyle(QuietButtonStyle(isLink: true))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func unavailableContent(symbol: String, title: String, description: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 24))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
            Text(description)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
