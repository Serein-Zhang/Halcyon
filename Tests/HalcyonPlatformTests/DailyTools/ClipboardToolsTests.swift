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

@Test @MainActor func clipboardBackupExpiresWithoutAvailabilityChecks() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    #expect(pasteboard.setString("Original", forType: .string))
    var currentInstant = ContinuousClock().now
    let beforeExpiry = currentInstant
    let expiresAt = beforeExpiry.advanced(by: .seconds(120))
    let scheduler = ManualClipboardCleanupScheduler()
    let tools = ClipboardTools(
        pasteboard: pasteboard,
        now: { currentInstant },
        scheduleCleanup: { deadline, action in scheduler.schedule(at: deadline, action: action) })
    #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: 8)))

    #expect(scheduler.deadline(0) == expiresAt)
    currentInstant = expiresAt
    scheduler.fire(0)
    currentInstant = beforeExpiry
    do {
        _ = try tools.undoClipboardChange()
        Issue.record("过期清理未经过 availability 仍应释放剪贴板备份。")
    } catch let error as DailyToolsPlatformError {
        #expect(error == .unavailable("没有可撤销的剪贴板改动。"))
    }
}

@Test @MainActor func clipboardBackupCleanupDoesNotDiscardReplacementBackup() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    #expect(pasteboard.setString("Original", forType: .string))
    let scheduler = ManualClipboardCleanupScheduler()
    let tools = ClipboardTools(
        pasteboard: pasteboard,
        scheduleCleanup: { deadline, action in scheduler.schedule(at: deadline, action: action) })
    #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: 8)))
    #expect(pasteboard.setString("New original", forType: .string))
    #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: 12)))

    #expect(scheduler.isCancelled(0))
    scheduler.fire(0)
    #expect(tools.availability(for: .undoClipboardChange) == .ready)
    #expect(try tools.undoClipboardChange() == .clipboardRestored)
    #expect(pasteboard.string(forType: .string) == "New original")
}

@Test @MainActor func failedClipboardUndoCanRetryBeforeOriginalExpiry() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    #expect(pasteboard.setString("Original", forType: .string))
    var currentInstant = ContinuousClock().now
    let expiresAt = currentInstant.advanced(by: .seconds(120))
    let scheduler = ManualClipboardCleanupScheduler()
    var writeAttempts = 0
    let tools = ClipboardTools(
        pasteboard: pasteboard,
        now: { currentInstant },
        scheduleCleanup: { deadline, action in scheduler.schedule(at: deadline, action: action) },
        writeRestoredItems: { board, items in
            writeAttempts += 1
            return writeAttempts > 1 && board.writeObjects(items)
        })
    #expect(try tools.clearClipboard() == .clipboard(.cleared))
    currentInstant = currentInstant.advanced(by: .seconds(119))

    do {
        _ = try tools.undoClipboardChange()
        Issue.record("恢复写入失败时应提示可以重试。")
    } catch let error as DailyToolsPlatformError {
        #expect(error == .operationFailed("未能恢复剪贴板，暂时保留了备份，请尽快重试。"))
    }
    #expect(scheduler.deadline(0) == expiresAt)
    #expect(!scheduler.isCancelled(0))
    #expect(tools.availability(for: .undoClipboardChange) == .ready)
    #expect(try tools.undoClipboardChange() == .clipboardRestored)
    #expect(pasteboard.string(forType: .string) == "Original")
    #expect(scheduler.isCancelled(0))
}

@Test @MainActor func failedClipboardUndoDoesNotExtendBackupExpiry() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    #expect(pasteboard.setString("Original", forType: .string))
    var currentInstant = ContinuousClock().now
    let expiresAt = currentInstant.advanced(by: .seconds(120))
    let scheduler = ManualClipboardCleanupScheduler()
    let tools = ClipboardTools(
        pasteboard: pasteboard,
        now: { currentInstant },
        scheduleCleanup: { deadline, action in scheduler.schedule(at: deadline, action: action) },
        writeRestoredItems: { _, _ in false })
    #expect(try tools.clearClipboard() == .clipboard(.cleared))
    currentInstant = currentInstant.advanced(by: .seconds(119))

    do {
        _ = try tools.undoClipboardChange()
        Issue.record("恢复写入失败时应保留未过期备份。")
    } catch let error as DailyToolsPlatformError {
        #expect(error == .operationFailed("未能恢复剪贴板，暂时保留了备份，请尽快重试。"))
    }
    #expect(tools.availability(for: .undoClipboardChange) == .ready)
    currentInstant = expiresAt
    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(reason: "没有可撤销的剪贴板改动。"))
    #expect(scheduler.isCancelled(0))
}

@Test @MainActor func failedClipboardUndoKeepsExternalWrite() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    #expect(pasteboard.setString("Original", forType: .string))
    let tools = ClipboardTools(
        pasteboard: pasteboard,
        writeRestoredItems: { board, _ in
            board.clearContents()
            #expect(board.setString("External", forType: .string))
            return false
        })
    #expect(try tools.clearClipboard() == .clipboard(.cleared))

    do {
        _ = try tools.undoClipboardChange()
        Issue.record("恢复写入失败且剪贴板已有新内容时应停止撤销。")
    } catch let error as DailyToolsPlatformError {
        #expect(error == .unavailable("剪贴板已有新内容，无法撤销。"))
    }
    #expect(pasteboard.string(forType: .string) == "External")
    #expect(
        tools.availability(for: .undoClipboardChange)
            == .unavailable(reason: "没有可撤销的剪贴板改动。"))
}

@Test @MainActor func recognizeClipboardTextKeepsContentCopiedDuringRecognition() async throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    let bitmap = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 1,
            pixelsHigh: 1,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0))
    let imageData = try #require(bitmap.representation(using: .tiff, properties: [:]))
    let imageItem = NSPasteboardItem()
    imageItem.setData(imageData, forType: .tiff)
    #expect(pasteboard.writeObjects([imageItem]))

    let started = AsyncStream<Void>.makeStream()
    let resume = AsyncStream<Void>.makeStream()
    let tools = ClipboardTools(
        pasteboard: pasteboard,
        recognize: { _ in
            started.continuation.yield(())
            started.continuation.finish()
            for await _ in resume.stream { break }
            return "识别结果"
        })
    let recognition = Task { try await tools.recognizeClipboardText() }
    for await _ in started.stream { break }

    // A new owner changes the pasteboard generation. Updating a type as the same owner does not.
    let recognitionGeneration = pasteboard.changeCount
    pasteboard.clearContents()
    #expect(pasteboard.changeCount != recognitionGeneration)
    #expect(pasteboard.setString("用户新复制的内容", forType: .string))
    resume.continuation.yield(())
    resume.continuation.finish()
    do {
        _ = try await recognition.value
        Issue.record("识别期间剪贴板已更新，应取消写回识别结果。")
    } catch let error as DailyToolsPlatformError {
        #expect(error == .operationFailed("剪贴板内容已更改，操作已取消。"))
    }
    #expect(pasteboard.string(forType: .string) == "用户新复制的内容")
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
@Test @MainActor func concealedAndTransientClipboardContentsAreNeverBackedUp() throws {
    for marker in [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
    ] {
        let pasteboard = testPasteboard()
        defer { pasteboard.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("Sensitive text", forType: .string)
        item.setData(Data(), forType: marker)
        #expect(pasteboard.writeObjects([item]))

        let tools = ClipboardTools(pasteboard: pasteboard)
        #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: 14)))
        #expect(
            tools.availability(for: .undoClipboardChange)
                == .unavailable(reason: "没有可撤销的剪贴板改动。"))

        let clearPasteboard = testPasteboard()
        defer { clearPasteboard.releaseGlobally() }
        let protectedItem = NSPasteboardItem()
        protectedItem.setString("Sensitive text", forType: .string)
        protectedItem.setData(Data(), forType: marker)
        #expect(clearPasteboard.writeObjects([protectedItem]))
        let clearTools = ClipboardTools(pasteboard: clearPasteboard)
        #expect(try clearTools.clearClipboard() == .clipboard(.clearedWithoutBackup))
        #expect(clearPasteboard.pasteboardItems?.isEmpty != false)
        #expect(
            clearTools.availability(for: .undoClipboardChange)
                == .unavailable(reason: "没有可撤销的剪贴板改动。"))
    }
}

@Test @MainActor func clipboardHTMLConversionHandlesChineseEntitiesAndVisibleLineBreaks() throws {
    let pasteboard = testPasteboard()
    defer { pasteboard.releaseGlobally() }
    let item = NSPasteboardItem()
    item.setData(
        Data(
            """
            <html><head><title>不应复制标题</title></head><body><p>你好 &amp; &#x4e16;界</p><p>第二段<br>换行</p><script>不应复制脚本</script><style>不应复制样式</style></body></html>
            """.utf8),
        forType: .html)
    #expect(pasteboard.writeObjects([item]))

    let tools = ClipboardTools(pasteboard: pasteboard)
    let expected = "你好 & 世界\n第二段\n换行"
    #expect(try tools.plainTextClipboard() == .clipboard(.plainText(characters: expected.count)))
    #expect(pasteboard.string(forType: .string) == expected)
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
@MainActor private final class ManualClipboardCleanupScheduler {
    private var actions: [@MainActor () -> Void] = []
    private var cancellations: [Bool] = []
    private var deadlines: [ContinuousClock.Instant] = []

    func schedule(
        at: ContinuousClock.Instant,
        action: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void {
        deadlines.append(at)
        let index = actions.count
        actions.append(action)
        cancellations.append(false)
        return { self.cancellations[index] = true }
    }

    func fire(_ index: Int) {
        actions[index]()
    }

    func deadline(_ index: Int) -> ContinuousClock.Instant {
        deadlines[index]
    }

    func isCancelled(_ index: Int) -> Bool {
        cancellations[index]
    }
}
