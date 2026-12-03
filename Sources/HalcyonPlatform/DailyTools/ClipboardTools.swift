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
        let expiresAt: Date
        let writtenChangeCount: Int
    }

    private enum ColorSample: Sendable {
        case cancelled
        case selected(String?)
    }

    private static let backupLifetime: TimeInterval = 2 * 60
    private static let noUndoReason = String(localized: "没有可撤销的剪贴板改动。")
    private static let changedReason = String(localized: "剪贴板已有新内容，无法撤销。")

    private let pasteboard: NSPasteboard
    private let now: () -> Date
    private var backup: Backup?

    package init(pasteboard: NSPasteboard = .general, now: @escaping () -> Date = Date.init) {
        self.pasteboard = pasteboard
        self.now = now
    }

    package func availability(for action: DailyToolAction) -> DailyToolActionAvailability {
        guard action == .undoClipboardChange else { return .ready }
        guard let backup else {
            return .unavailable(reason: Self.noUndoReason)
        }
        guard now() < backup.expiresAt else {
            self.backup = nil
            return .unavailable(reason: Self.noUndoReason)
        }
        guard pasteboard.changeCount == backup.writtenChangeCount else {
            self.backup = nil
            return .unavailable(reason: Self.changedReason)
        }
        return .ready
    }

    package func plainTextClipboard() throws -> DailyToolActionResult {
        guard let text = plainTextOnPasteboard(), !text.isEmpty else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "剪贴板里没有文字。"))
        }
        try replaceClipboard(with: text)
        return .clipboard(.plainText(characters: text.count))
    }

    package func recognizeClipboardText() async throws -> DailyToolActionResult {
        guard let imageData = imageDataOnPasteboard() else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "剪贴板里没有图片。"))
        }
        try Task.checkCancellation()
        let text = try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try recognizeImageText(imageData)
        }.value
        try Task.checkCancellation()
        guard !text.isEmpty else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "图片中没有识别到文字。"))
        }
        try replaceClipboard(with: text)
        return .clipboard(.recognizedText(characters: text.count))
    }

    package func clearClipboard() throws -> DailyToolActionResult {
        guard !(pasteboard.pasteboardItems ?? []).isEmpty else { return .completed }
        let previous = savedItems()
        backup = nil
        pasteboard.clearContents()
        backup = Backup(
            items: previous,
            expiresAt: now().addingTimeInterval(Self.backupLifetime),
            writtenChangeCount: pasteboard.changeCount)
        return .clipboard(.cleared)
    }

    package func undoClipboardChange() throws -> DailyToolActionResult {
        if case .unavailable(let reason, _) = availability(for: .undoClipboardChange) {
            throw DailyToolsPlatformError.unavailable(reason)
        }
        guard let backup else {
            throw DailyToolsPlatformError.unavailable(Self.noUndoReason)
        }
        self.backup = nil
        guard restore(backup.items) else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "无法恢复剪贴板。"))
        }
        return .clipboardRestored
    }

    package func pickColor() async throws -> DailyToolActionResult {
        switch await sampleColor() {
        case .cancelled:
            return .cancelled
        case .selected(let hex):
            guard let hex else {
                throw DailyToolsPlatformError.operationFailed(String(localized: "无法将所选颜色转换为 sRGB。"))
            }
            try replaceClipboard(with: hex)
            return .clipboard(.pickedColor(hex: hex))
        }
    }

    package static func hexString(from color: NSColor) -> String? {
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
        for (type, documentType) in [
            (NSPasteboard.PasteboardType.rtf, NSAttributedString.DocumentType.rtf),
            (.html, .html),
        ] {
            guard let data = pasteboard.data(forType: type),
                  let text = try? NSAttributedString(
                    data: data,
                    options: [.documentType: documentType],
                    documentAttributes: nil).string,
                  !text.isEmpty else { continue }
            return text
        }
        return nil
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

    private func replaceClipboard(with text: String) throws {
        let previous = savedItems()
        backup = nil
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            _ = restore(previous)
            throw DailyToolsPlatformError.operationFailed(String(localized: "无法写入剪贴板。"))
        }
        backup = Backup(
            items: previous,
            expiresAt: now().addingTimeInterval(Self.backupLifetime),
            writtenChangeCount: pasteboard.changeCount)
    }

    private func savedItems() -> [SavedItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            SavedItem(values: item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return SavedValue(type: type, data: Data(data))
            })
        }
    }

    private func restore(_ items: [SavedItem]) -> Bool {
        pasteboard.clearContents()
        let restoredItems = items.map { savedItem in
            let item = NSPasteboardItem()
            for value in savedItem.values {
                item.setData(Data(value.data), forType: value.type)
            }
            return item
        }
        guard !restoredItems.isEmpty else { return true }
        return pasteboard.writeObjects(restoredItems)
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
