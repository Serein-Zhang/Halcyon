import AppKit
import Foundation
import Testing

@testable import HalcyonPlatform

@Test @MainActor func clipboardPlainTextChangeCanRestoreEveryOriginalItemAndType() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }

    let first = NSPasteboardItem()
    first.setString("Hello", forType: .string)
    let customType = NSPasteboard.PasteboardType("com.example.halcyon-test")
    first.setData(Data([1, 2, 3]), forType: customType)
    let second = NSPasteboardItem()
    second.setString("Second", forType: .string)
    #expect(pasteboard.writeObjects([first, second]))

    let tools = ClipboardTools(pasteboard: pasteboard)
    // macOS joins the string of every item when asked for the pasteboard's string.
    let original = try #require(pasteboard.string(forType: .string))
    #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: original.count)))
    #expect(pasteboard.pasteboardItems?.count == 1)
    #expect(pasteboard.pasteboardItems?.first?.types == [.string])
    #expect(pasteboard.string(forType: .string) == original)
    #expect(tools.availability(for: .undoClipboardChange) == .ready)

    #expect(try tools.undoClipboardChange() == .clipboardRestored)
    let restoredItems = try #require(pasteboard.pasteboardItems)
    #expect(restoredItems.count == 2)
    #expect(restoredItems[0].string(forType: .string) == "Hello")
    #expect(restoredItems[0].data(forType: customType) == Data([1, 2, 3]))
    #expect(restoredItems[1].string(forType: .string) == "Second")
    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(
                reason: "没有可撤销的剪贴板改动。"))
}

@Test @MainActor func clipboardPlainTextCanBeConvertedFromRTF() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    let item = NSPasteboardItem()
    item.setData(Data("{\\rtf1\\ansi Plain}".utf8), forType: .rtf)
    #expect(pasteboard.writeObjects([item]))

    let tools = ClipboardTools(pasteboard: pasteboard)
    #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: 5)))
    #expect(pasteboard.string(forType: .string) == "Plain")
}

@Test @MainActor func clearClipboardCanBeUndoneAndEmptyClearDoesNotCreateBackup() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    let item = NSPasteboardItem()
    item.setString("Restore me", forType: .string)
    item.setData(Data([9, 8]), forType: .init("com.example.halcyon-clear-test"))
    #expect(pasteboard.writeObjects([item]))

    let tools = ClipboardTools(pasteboard: pasteboard)
    #expect(try tools.clearClipboard() == .clipboard(.cleared))
    #expect(pasteboard.pasteboardItems?.isEmpty != false)
    #expect(try tools.undoClipboardChange() == .clipboardRestored)
    #expect(pasteboard.string(forType: .string) == "Restore me")

    pasteboard.clearContents()
    #expect(try tools.clearClipboard() == .completed)
    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(
                reason: "没有可撤销的剪贴板改动。"))
}

@Test @MainActor func expiredClipboardBackupIsUnavailableAndDiscarded() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    #expect(pasteboard.setString("Original", forType: .string))
    var currentDate = Date(timeIntervalSince1970: 1_000)
    let tools = ClipboardTools(pasteboard: pasteboard, now: { currentDate })
    #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: 8)))

    currentDate.addTimeInterval(120)
    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(
                reason: "没有可撤销的剪贴板改动。"))
    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(
                reason: "没有可撤销的剪贴板改动。"))
}

@Test @MainActor func externalClipboardWriteInvalidatesUndoBackup() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    #expect(pasteboard.setString("Original", forType: .string))
    let tools = ClipboardTools(pasteboard: pasteboard)
    #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: 8)))
    pasteboard.clearContents()
    #expect(pasteboard.setString("External", forType: .string))

    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(
                reason: "剪贴板已有新内容，无法撤销。"))
    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(
                reason: "没有可撤销的剪贴板改动。"))
}

@Test @MainActor func colorHexUsesSRGBAndConvertsOtherColorSpaces() throws {
    #expect(
        ClipboardTools.hexString(from: NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 1))
            == "#FF0080")
    // Gray converts to sRGB without gamut mapping, unlike device CMYK.
    let gray = NSColor(white: 1, alpha: 1)
    #expect(ClipboardTools.hexString(from: gray) == "#FFFFFF")
}

@Test @MainActor func clipboardWithoutTextFailsWithoutChangingContents() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    let item = NSPasteboardItem()
    item.setData(Data([4, 5, 6]), forType: .init("com.example.halcyon-no-text"))
    #expect(pasteboard.writeObjects([item]))
    let countBefore = pasteboard.changeCount
    let tools = ClipboardTools(pasteboard: pasteboard)

    do {
        _ = try tools.plainTextClipboard()
        Issue.record("没有文字的剪贴板内容应当报错。")
    } catch let error as DailyToolsPlatformError {
        #expect(error == .operationFailed("剪贴板里没有文字。"))
    }
    #expect(pasteboard.changeCount == countBefore)
    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(
                reason: "没有可撤销的剪贴板改动。"))
}

@MainActor private func testPasteboard() -> NSPasteboard {
    NSPasteboard(name: .init("HalcyonTests.\(UUID().uuidString)"))
}
