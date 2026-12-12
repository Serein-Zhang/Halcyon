import Foundation
import Testing
@testable import HalcyonApp

struct LicenseNoticesTests {
    @Test func decodeNormalizesTextAndPreservesValidContent() {
        let source = "\u{FEFF}  MIT\r\n  second\rthird\r\n\r\n"
        #expect(LicenseDocumentLoader.decode(Data(source.utf8)) == .text("  MIT\n  second\nthird"))

        let polishText = "Lesiński"
        #expect(LicenseDocumentLoader.decode(Data(polishText.utf8)) == .text(polishText))
        #expect(LicenseDocumentLoader.decode(Data("left\tright".utf8)) == .text("left\tright"))
    }

    @Test func decodeRejectsMalformedOrUnsafeText() {
        #expect(LicenseDocumentLoader.decode(Data([0x48, 0xFF, 0xFE, 0x49])) == .unreadable)
        #expect(LicenseDocumentLoader.decode(Data("left\u{0000}right".utf8)) == .unreadable)
        #expect(LicenseDocumentLoader.decode(Data("left\u{0007}right".utf8)) == .unreadable)
        #expect(LicenseDocumentLoader.decode(Data("left\u{FFFD}right".utf8)) == .unreadable)

        let oversized = Data(repeating: 0x41, count: LicenseDocumentLoader.maximumByteCount + 1)
        #expect(LicenseDocumentLoader.decode(oversized) == .unreadable)
    }

    @Test func decodeDistinguishesEmptyContent() {
        #expect(LicenseDocumentLoader.decode(Data(" \t\r\n \n".utf8)) == .empty)
        #expect(LicenseDocumentLoader.decode(Data()) == .empty)
    }

    @Test func documentCasesMatchTheBundledResourceContract() {
        #expect(LicenseDocument.allCases == [.halcyon, .thirdPartyIndex, .sparkle])
        #expect(LicenseDocument.allCases.map(\.fileName) == [
            "LICENSE",
            "THIRD_PARTY_NOTICES.md",
            "Sparkle-LICENSE.txt",
        ])
        #expect(LicenseDocument.allCases.map(\.isMarkdown) == [false, true, false])
    }

    @Test func loaderHandlesMissingDirectoriesFilesAndUnreadableData() throws {
        #expect(LicenseDocumentLoader(resourceDirectory: nil).load(.halcyon) == .missing)

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LicenseNoticesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        let loader = LicenseDocumentLoader(resourceDirectory: directory)
        for document in LicenseDocument.allCases {
            #expect(loader.load(document) == .missing)
        }

        let licenseURL = directory.appendingPathComponent(LicenseDocument.halcyon.fileName, isDirectory: false)
        try FileManager.default.createDirectory(at: licenseURL, withIntermediateDirectories: false)
        #expect(loader.load(.halcyon) == .missing)
        try FileManager.default.removeItem(at: licenseURL)

        try Data("合法许可文本\n".utf8).write(to: licenseURL)
        #expect(loader.load(.halcyon) == .text("合法许可文本"))

        try Data([0x48, 0xFF, 0xFE, 0x49]).write(to: licenseURL)
        #expect(loader.load(.halcyon) == .unreadable)
    }

    @Test func repositoryResourcesAndThirdPartyMarkdownAreReadableAndWellFormed() {
        var repositoryRoot = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 {
            repositoryRoot.deleteLastPathComponent()
        }

        let loader = LicenseDocumentLoader(resourceDirectory: repositoryRoot)
        #expect(textValue(loader.load(.halcyon)) != nil)
        #expect(loader.load(.sparkle) == .missing)

        let noticesContent = loader.load(.thirdPartyIndex)
        let noticesText = textValue(noticesContent)
        #expect(noticesText != nil)
        guard let noticesText else { return }

        let blocks = NoticeMarkdown.blocks(from: noticesText)
        #expect(blocks.contains { block in
            if case .heading = block { return true }
            return false
        })

        let tables = blocks.compactMap { block -> (header: [String], rows: [[String]])? in
            guard case let .table(header, rows) = block else { return nil }
            return (header, rows)
        }
        #expect(tables.contains { !$0.rows.isEmpty })

        for table in tables {
            let headerIsSeparator = table.header.allSatisfy { cell in
                let trimmed = cell.trimmingCharacters(in: .whitespacesAndNewlines)
                return !trimmed.isEmpty && trimmed.allSatisfy { $0 == "-" || $0 == ":" }
            }
            #expect(!headerIsSeparator)
            for row in table.rows {
                #expect(row.count == table.header.count)
            }
        }
    }

    @Test func blocksParseHeadingsParagraphsAndNormalizedTables() {
        let source = """
            # 标题
            ## 小节

            第一行
            第二行

            | 名称 | 说明 |
            |---|:--:|
            | 简短 |
            | 多 | 正常 | 多余 |

            | 独立表头 |
            紧跟表格的段落
            """

        #expect(NoticeMarkdown.blocks(from: source) == [
            .heading(level: 1, text: "标题"),
            .heading(level: 2, text: "小节"),
            .paragraph("第一行\n第二行"),
            .table(header: ["名称", "说明"], rows: [["简短", ""], ["多", "正常"]]),
            .table(header: ["独立表头"], rows: []),
            .paragraph("紧跟表格的段落"),
        ])
    }

    @Test func cellsSupportEscapedPipesAndRowsWithoutOuterPipes() {
        #expect(NoticeMarkdown.cells(from: "| a | b\\|c | d |") == ["a", "b|c", "d"])
        #expect(NoticeMarkdown.cells(from: "a | b") == ["a", "b"])
    }

    @Test func inlineTextRemovesLinksAndShowsExternalURLsAsText() {
        let relativeLink = NoticeMarkdown.inlineText("见 [MIT 许可证](LICENSE)")
        #expect(String(relativeLink.characters) == "见 MIT 许可证")
        #expect(relativeLink.runs.allSatisfy { $0.link == nil })

        let externalLink = NoticeMarkdown.inlineText("[上游](https://example.com/x)")
        #expect(String(externalLink.characters).contains("https://example.com/x"))
        #expect(externalLink.runs.allSatisfy { $0.link == nil })

        let inlineCode = NoticeMarkdown.inlineText("`bsdiff.c`")
        #expect(String(inlineCode.characters) == "bsdiff.c")
    }
}

private func textValue(_ content: LicenseDocumentContent) -> String? {
    guard case let .text(text) = content else { return nil }
    return text
}
