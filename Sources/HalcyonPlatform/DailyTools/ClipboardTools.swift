import AppKit
import Foundation
import Vision

@MainActor
package final class ClipboardTools {
    private struct SavedValue {
        let type: NSPasteboard.PasteboardType
        let data: Data
    }

    private struct SavedItem {
        let values: [SavedValue]
    }

    private struct Backup {
        let items: [SavedItem]
        let expiresAt: ContinuousClock.Instant
        let writtenChangeCount: Int
        let id: UUID
    }

    private enum ColorSample: Sendable {
        case cancelled
        case selected(String?)
    }

    private enum RestoreResult {
        case restored
        case writeFailed(currentChangeCount: Int)
        case clipboardChanged
    }

    private static let backupLifetime: Duration = .seconds(120)
    private static let protectedTypes = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
    ]
    private static let noUndoReason = String(localized: "没有可撤销的剪贴板改动。")
    private static let changedReason = String(localized: "剪贴板已有新内容，无法撤销。")
    private static let changedOperationReason = String(localized: "剪贴板内容已更改，操作已取消。")
    private static let incompleteBackupReason = String(localized: "无法完整备份剪贴板内容，操作已取消。")
    private static let restoreRetryReason = String(localized: "未能恢复剪贴板，暂时保留了备份，请尽快重试。")

    private let pasteboard: NSPasteboard
    private let now: () -> ContinuousClock.Instant
    private let recognize: (Data) async throws -> String
    private let scheduleCleanup: @MainActor (
        ContinuousClock.Instant,
        @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void
    private let writeRestoredItems: @MainActor (NSPasteboard, [NSPasteboardItem]) -> Bool
    private var cancelCleanup: (@MainActor () -> Void)?
    private var backup: Backup?

    package init(
        pasteboard: NSPasteboard = .general,
        now: @escaping () -> ContinuousClock.Instant = { ContinuousClock().now },
        recognize: @escaping (Data) async throws -> String = { imageData in
            try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return try recognizeImageText(imageData)
            }.value
        },
        scheduleCleanup: (@MainActor (
            ContinuousClock.Instant,
            @escaping @MainActor () -> Void
        ) -> @MainActor () -> Void)? = nil,
        writeRestoredItems: @escaping @MainActor (NSPasteboard, [NSPasteboardItem]) -> Bool = {
            pasteboard, items in pasteboard.writeObjects(items)
        }
    ) {
        self.pasteboard = pasteboard
        self.now = now
        self.recognize = recognize
        self.writeRestoredItems = writeRestoredItems
        self.scheduleCleanup = scheduleCleanup ?? { expiresAt, action in
            let task = Task { @MainActor in
                do {
                    try await ContinuousClock().sleep(until: expiresAt)
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                action()
            }
            return { task.cancel() }
        }
    }

    private func discardBackup() {
        cancelCleanup?()
        cancelCleanup = nil
        backup = nil
    }

    private func saveBackup(_ items: [SavedItem], writtenChangeCount: Int) {
        let id = UUID()
        let expiresAt = now().advanced(by: Self.backupLifetime)
        backup = Backup(
            items: items,
            expiresAt: expiresAt,
            writtenChangeCount: writtenChangeCount,
            id: id)
        cancelCleanup = scheduleCleanup(expiresAt) { [weak self] in
            guard let self, self.backup?.id == id else { return }
            self.discardBackup()
        }
    }

    private func requireUnchangedClipboard(since expectedChangeCount: Int) throws {
        guard pasteboard.changeCount == expectedChangeCount else {
            throw DailyToolsPlatformError.operationFailed(Self.changedOperationReason)
        }
    }

    private func containsProtectedType(expectedChangeCount: Int) throws -> Bool {
        try requireUnchangedClipboard(since: expectedChangeCount)
        let boardTypes = pasteboard.types ?? []
        let items = pasteboard.pasteboardItems ?? []
        let hasProtectedType =
            boardTypes.contains(where: Self.protectedTypes.contains)
            || items.contains { item in
                item.types.contains(where: Self.protectedTypes.contains)
            }
        try requireUnchangedClipboard(since: expectedChangeCount)
        return hasProtectedType
    }

    private func savedItems(expectedChangeCount: Int) throws -> [SavedItem] {
        try requireUnchangedClipboard(since: expectedChangeCount)
        let items = pasteboard.pasteboardItems ?? []
        var savedItems: [SavedItem] = []
        savedItems.reserveCapacity(items.count)
        for item in items {
            let types = item.types
            try requireUnchangedClipboard(since: expectedChangeCount)
            var values: [SavedValue] = []
            values.reserveCapacity(types.count)
            for type in types {
                let data = item.data(forType: type)
                try requireUnchangedClipboard(since: expectedChangeCount)
                guard let data else {
                    throw DailyToolsPlatformError.operationFailed(Self.incompleteBackupReason)
                }
                values.append(SavedValue(type: type, data: Data(data)))
            }
            savedItems.append(SavedItem(values: values))
        }
        try requireUnchangedClipboard(since: expectedChangeCount)
        return savedItems
    }

    private func restore(_ items: [SavedItem], expectedChangeCount: Int) -> RestoreResult {
        var restoredItems: [NSPasteboardItem] = []
        restoredItems.reserveCapacity(items.count)
        for savedItem in items {
            let item = NSPasteboardItem()
            for value in savedItem.values {
                guard item.setData(value.data, forType: value.type) else {
                    return pasteboard.changeCount == expectedChangeCount
                        ? .writeFailed(currentChangeCount: expectedChangeCount)
                        : .clipboardChanged
                }
            }
            restoredItems.append(item)
        }
        guard pasteboard.changeCount == expectedChangeCount else { return .clipboardChanged }
        let clearedChangeCount = pasteboard.clearContents()
        guard pasteboard.changeCount == clearedChangeCount else { return .clipboardChanged }
        guard !restoredItems.isEmpty else { return .restored }
        guard writeRestoredItems(pasteboard, restoredItems) else {
            return pasteboard.changeCount == clearedChangeCount
                ? .writeFailed(currentChangeCount: clearedChangeCount)
                : .clipboardChanged
        }
        return .restored
    }

    package func availability(for action: DailyToolAction) -> DailyToolActionAvailability {
        guard action == .undoClipboardChange else { return .ready }
        guard let backup else {
            return .unavailable(reason: Self.noUndoReason)
        }
        guard now() < backup.expiresAt else {
            discardBackup()
            return .unavailable(reason: Self.noUndoReason)
        }
        guard pasteboard.changeCount == backup.writtenChangeCount else {
            discardBackup()
            return .unavailable(reason: Self.changedReason)
        }
        return .ready
    }

    package func plainTextClipboard() throws -> DailyToolActionResult {
        let expectedChangeCount = pasteboard.changeCount
        guard let text = plainTextOnPasteboard(), !text.isEmpty else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "剪贴板里没有文字。"))
        }
        try replaceClipboard(with: text, expectedChangeCount: expectedChangeCount)
        return .clipboard(.plainText(characters: text.count))
    }

    package func recognizeClipboardText() async throws -> DailyToolActionResult {
        let expectedChangeCount = pasteboard.changeCount
        guard let imageData = imageDataOnPasteboard() else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "剪贴板里没有图片。"))
        }
        try requireUnchangedClipboard(since: expectedChangeCount)
        try Task.checkCancellation()
        let text = try await recognize(imageData)
        try Task.checkCancellation()
        try requireUnchangedClipboard(since: expectedChangeCount)
        guard !text.isEmpty else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "图片中没有识别到文字。"))
        }
        try replaceClipboard(with: text, expectedChangeCount: expectedChangeCount)
        return .clipboard(.recognizedText(characters: text.count))
    }

    package func clearClipboard() throws -> DailyToolActionResult {
        let expectedChangeCount = pasteboard.changeCount
        let items = pasteboard.pasteboardItems ?? []
        guard !items.isEmpty else {
            try requireUnchangedClipboard(since: expectedChangeCount)
            return .completed
        }
        if try containsProtectedType(expectedChangeCount: expectedChangeCount) {
            try requireUnchangedClipboard(since: expectedChangeCount)
            discardBackup()
            let clearedChangeCount = pasteboard.clearContents()
            guard pasteboard.changeCount == clearedChangeCount else {
                throw DailyToolsPlatformError.operationFailed(Self.changedOperationReason)
            }
            return .clipboard(.clearedWithoutBackup)
        }
        let previous = try savedItems(expectedChangeCount: expectedChangeCount)
        try requireUnchangedClipboard(since: expectedChangeCount)
        discardBackup()
        try requireUnchangedClipboard(since: expectedChangeCount)
        let clearedChangeCount = pasteboard.clearContents()
        guard pasteboard.changeCount == clearedChangeCount else {
            throw DailyToolsPlatformError.operationFailed(Self.changedOperationReason)
        }
        saveBackup(previous, writtenChangeCount: clearedChangeCount)
        return .clipboard(.cleared)
    }

    package func undoClipboardChange() throws -> DailyToolActionResult {
        if case .unavailable(let reason, _) = availability(for: .undoClipboardChange) {
            throw DailyToolsPlatformError.unavailable(reason)
        }
        guard let backup else {
            throw DailyToolsPlatformError.unavailable(Self.noUndoReason)
        }
        switch restore(backup.items, expectedChangeCount: backup.writtenChangeCount) {
        case .restored:
            discardBackup()
            return .clipboardRestored
        case .clipboardChanged:
            discardBackup()
            throw DailyToolsPlatformError.unavailable(Self.changedReason)
        case .writeFailed(let currentChangeCount):
            guard pasteboard.changeCount == currentChangeCount else {
                discardBackup()
                throw DailyToolsPlatformError.unavailable(Self.changedReason)
            }
            guard now() < backup.expiresAt else {
                discardBackup()
                throw DailyToolsPlatformError.operationFailed(String(localized: "无法恢复剪贴板。"))
            }
            self.backup = Backup(
                items: backup.items,
                expiresAt: backup.expiresAt,
                writtenChangeCount: currentChangeCount,
                id: backup.id)
            throw DailyToolsPlatformError.operationFailed(Self.restoreRetryReason)
        }
    }

    package func pickColor() async throws -> DailyToolActionResult {
        let expectedChangeCount = pasteboard.changeCount
        switch await sampleColor() {
        case .cancelled:
            return .cancelled
        case .selected(let hex):
            guard let hex else {
                throw DailyToolsPlatformError.operationFailed(String(localized: "无法将所选颜色转换为 sRGB。"))
            }
            try replaceClipboard(with: hex, expectedChangeCount: expectedChangeCount)
            return .clipboard(.pickedColor(hex: hex))
        }
    }

    package nonisolated static func hexString(from color: NSColor) -> String? {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        let components = [color.redComponent, color.greenComponent, color.blueComponent]
        guard components.allSatisfy(\.isFinite) else { return nil }
        let channels = components.map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
    }

    private func sampleColor() async -> ColorSample {
        await withCheckedContinuation { continuation in
            NSColorSampler().show { color in
                guard let color else {
                    continuation.resume(returning: .cancelled)
                    return
                }
                continuation.resume(returning: .selected(Self.hexString(from: color)))
            }
        }
    }

    private func plainTextOnPasteboard() -> String? {
        if let text = pasteboard.string(forType: .string), !text.isEmpty { return text }
        if let data = pasteboard.data(forType: .rtf),
           let text = try? NSAttributedString(
            data: data,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil).string,
           !text.isEmpty {
            return text
        }
        guard let data = pasteboard.data(forType: .html),
              let text = plainTextFromHTML(data),
              !text.isEmpty else { return nil }
        return text
    }

    private func imageDataOnPasteboard() -> Data? {
        if let image = NSImage(pasteboard: pasteboard), let data = image.tiffRepresentation {
            return data
        }
        guard let urls = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [NSURL] else {
            return nil
        }
        for url in urls {
            guard let image = NSImage(contentsOf: url as URL), let data = image.tiffRepresentation else {
                continue
            }
            return data
        }
        return nil
    }

    private func replaceClipboard(with text: String, expectedChangeCount: Int) throws {
        try requireUnchangedClipboard(since: expectedChangeCount)
        let containsProtectedType = try containsProtectedType(
            expectedChangeCount: expectedChangeCount)
        let previous = containsProtectedType
            ? nil
            : try savedItems(expectedChangeCount: expectedChangeCount)
        try requireUnchangedClipboard(since: expectedChangeCount)
        discardBackup()
        try requireUnchangedClipboard(since: expectedChangeCount)
        let clearedChangeCount = pasteboard.clearContents()
        guard pasteboard.changeCount == clearedChangeCount else {
            throw DailyToolsPlatformError.operationFailed(Self.changedOperationReason)
        }
        guard pasteboard.setString(text, forType: .string) else {
            if let previous {
                _ = restore(previous, expectedChangeCount: clearedChangeCount)
            }
            throw DailyToolsPlatformError.operationFailed(String(localized: "无法写入剪贴板。"))
        }
        let writtenChangeCount = pasteboard.changeCount
        if let previous {
            saveBackup(previous, writtenChangeCount: writtenChangeCount)
        }
    }
}

private func plainTextFromHTML(_ data: Data) -> String? {
    let options: XMLNode.Options = [.documentTidyHTML, .nodeLoadExternalEntitiesNever]
    // The data initializer's HTML tidier can assume a legacy encoding without a charset hint.
    let document: XMLDocument?
    if let utf8 = String(data: data, encoding: .utf8) {
        document = try? XMLDocument(xmlString: utf8, options: options)
    } else {
        document = try? XMLDocument(data: data, options: options)
    }
    guard let body = document?.rootElement()?.elements(forName: "body").first else { return nil }
    let text = visibleHTMLText(in: body).trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
}

private let htmlBlockElementNames: Set<String> = [
    "address", "article", "aside", "blockquote", "div", "dl", "fieldset", "figcaption",
    "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr",
    "li", "main", "nav", "ol", "p", "pre", "section", "table", "tr", "ul",
]

private func visibleHTMLText(in element: XMLElement) -> String {
    var result = ""
    for child in element.children ?? [] {
        guard let childElement = child as? XMLElement else {
            guard child.kind == .text else { continue }
            let text = child.stringValue ?? ""
            if text.allSatisfy(\.isWhitespace) {
                if text.contains(where: \.isNewline) {
                    appendHTMLBoundary(to: &result)
                } else {
                    result += text
                }
            } else {
                result += text
            }
            continue
        }
        let name = childElement.name?.lowercased() ?? ""
        guard !["script", "style", "template", "noscript"].contains(name) else { continue }
        if name == "br" {
            result.append("\n")
            continue
        }
        let isBlock = htmlBlockElementNames.contains(name)
        if isBlock { appendHTMLBoundary(to: &result) }
        result += visibleHTMLText(in: childElement)
        if isBlock { appendHTMLBoundary(to: &result) }
    }
    return result
}

private func appendHTMLBoundary(to text: inout String) {
    while let last = text.last, last.isWhitespace, last != "\n" {
        text.removeLast()
    }
    if !text.isEmpty, !text.hasSuffix("\n") {
        text.append("\n")
    }
}

private func recognizeImageText(_ imageData: Data) throws -> String {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
    request.usesLanguageCorrection = true
    try VNImageRequestHandler(data: imageData, options: [:]).perform([request])

    let lines = (request.results ?? []).compactMap { observation -> (bounds: CGRect, text: String)? in
        guard let text = observation.topCandidates(1).first?.string else { return nil }
        return (observation.boundingBox, text)
    }
    return lines.sorted { lhs, rhs in
        if lhs.bounds.midY != rhs.bounds.midY { return lhs.bounds.midY > rhs.bounds.midY }
        return lhs.bounds.minX < rhs.bounds.minX
    }.map(\.text).joined(separator: "\n")
}
