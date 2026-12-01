// 清晏 DMG 的离屏版式工具：画背景、写 Finder 的 .DS_Store、读回核对、渲染近似预览。
// 由 build-dmg.sh / dmg-check.sh 与 dmg-ds-store.swift、Sources/Brand/BrandMark.swift 一起编译，
// 全程不启动 Finder、不用 AppleScript。
//
//   dmg-layout background <out.tiff> <卷名> <最低 macOS 版本或空串>
//   dmg-layout ds-store   <卷挂载点> <应用包名>
//   dmg-layout inspect    <卷挂载点> <应用包名>
//   dmg-layout preview    <卷挂载点> <应用包名> <证据目录>

import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 版式常量，单位 pt，左上原点，与 Finder 的 Iloc 坐标一致（图标中心）。
/// 预留标题栏与 Finder 可能仍显示的状态栏、路径栏；品牌、指引和页脚均在安全区内。
enum Layout {
    static let canvas = CGSize(width: 640, height: 480)
    static let visibleHeight: CGFloat = 388
    static let windowOrigin = CGPoint(x: 200, y: 140)
    static let iconSize: CGFloat = 128
    static let textSize: CGFloat = 13
    static let appCenter = CGPoint(x: 168, y: 230)
    static let applicationsCenter = CGPoint(x: 472, y: 230)
    static let applicationsName = "Applications"
    static let backgroundPath = ".background/background.tiff"
}

/// DESIGN.md 的浅色令牌。选浅色：Finder 在浅色外观下用深色写图标名，背景与标签对比可靠。
enum Palette {
    static let canvas = srgb(0xF4F5F7)
    static let textPrimary = srgb(0x0F1115)
    static let textSecondary = srgb(0x5B6270)
    static let textTertiary = srgb(0x777F8D)
    static let accentText = srgb(0x076F91)
    static let accentHalo = srgb(0x2FB8E0)
    static let hairline = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.07)
    static let scale = NSColor(srgbRed: 15 / 255, green: 17 / 255, blue: 21 / 255, alpha: 0.22)

    static func srgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

struct ToolError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// MARK: - 背景

func text(_ string: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, kern: CGFloat = 0)
    -> NSAttributedString
{
    NSAttributedString(
        string: string,
        attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .kern: kern,
        ])
}

func drawBackground(volumeName: String, minimumSystem: String) {
    let width = Layout.canvas.width
    guard let context = NSGraphicsContext.current?.cgContext else { return }

    Palette.canvas.setFill()
    CGRect(origin: .zero, size: Layout.canvas).fill()

    // 顶部一层极淡的翠羽光晕（DESIGN 状态氛围：浅色 ≤ 0.10）。
    let halo = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            Palette.accentHalo.withAlphaComponent(0.08).cgColor,
            Palette.accentHalo.withAlphaComponent(0).cgColor,
        ] as CFArray,
        locations: [0, 1]
    )!
    context.drawRadialGradient(
        halo, startCenter: CGPoint(x: width / 2, y: -60), startRadius: 0,
        endCenter: CGPoint(x: width / 2, y: -60), endRadius: 360, options: []
    )

    // 品牌行：线稿翠鸟扇形标 + 清晏 Halcyon，居中。
    let markHeight: CGFloat = 13
    let bounds = BrandMark.glyphBoundsInTile
    let markWidth = markHeight * bounds.width / bounds.height
    let chinese = text("清晏", size: 13, weight: .semibold, color: Palette.textPrimary, kern: 1)
    let latin = text("Halcyon", size: 13, weight: .regular, color: Palette.textSecondary, kern: 0.4)
    let rowWidth = markWidth + 8 + chinese.size().width + 6 + latin.size().width
    var x = (width - rowWidth) / 2
    let rowMid: CGFloat = 44
    context.addPath(
        BrandMark.glyphPath(
            fitting: CGRect(x: x, y: rowMid - markHeight / 2, width: markWidth, height: markHeight))
    )
    context.setFillColor(Palette.textPrimary.cgColor)
    context.fillPath()
    x += markWidth + 8
    chinese.draw(at: CGPoint(x: x, y: rowMid - chinese.size().height / 2))
    x += chinese.size().width + 6
    latin.draw(at: CGPoint(x: x, y: rowMid - latin.size().height / 2))

    // 双语指引。
    let heading = text(
        "将清晏拖入「应用程序」即可完成安装", size: 19, weight: .semibold, color: Palette.textPrimary, kern: 0.5)
    heading.draw(at: CGPoint(x: (width - heading.size().width) / 2, y: 76))
    let subheading = text(
        "Drag Halcyon to Applications to install", size: 13, weight: .regular,
        color: Palette.textSecondary, kern: 0.2)
    subheading.draw(at: CGPoint(x: (width - subheading.size().width) / 2, y: 106))

    // 两个图标之间是一段仪表刻度，末端翠羽箭头。
    let y = Layout.appCenter.y
    let start = Layout.appCenter.x + Layout.iconSize / 2 + 26
    let end = Layout.applicationsCenter.x - Layout.iconSize / 2 - 26
    let step: CGFloat = 8
    let ticks = Int(((end - 14 - start) / step).rounded(.down))
    context.setLineCap(.butt)
    context.setLineWidth(1)
    context.setStrokeColor(Palette.scale.cgColor)
    for index in 0...ticks {
        let tickX = (start + CGFloat(index) * step).rounded() + 0.5
        let half: CGFloat = index % 4 == 0 ? 4 : 2
        context.move(to: CGPoint(x: tickX, y: y - half))
        context.addLine(to: CGPoint(x: tickX, y: y + half))
    }
    context.strokePath()
    context.setStrokeColor(Palette.accentText.cgColor)
    context.setLineWidth(1.5)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    let lineStart = start + CGFloat(ticks) * step + 6
    context.move(to: CGPoint(x: lineStart, y: y))
    context.addLine(to: CGPoint(x: end, y: y))
    context.move(to: CGPoint(x: end - 6, y: y - 6))
    context.addLine(to: CGPoint(x: end, y: y))
    context.addLine(to: CGPoint(x: end - 6, y: y + 6))
    context.strokePath()

    // 页脚位于安全区内，Finder 显示底部栏时仍完整可读。
    let footerLine: CGFloat = 356.5
    Palette.hairline.setStroke()
    let rule = NSBezierPath()
    rule.move(to: CGPoint(x: 40, y: footerLine))
    rule.line(to: CGPoint(x: width - 40, y: footerLine))
    rule.lineWidth = 1
    rule.stroke()
    let left = text(volumeName, size: 11, weight: .medium, color: Palette.textTertiary, kern: 0.3)
    left.draw(at: CGPoint(x: 40, y: 368))
    if !minimumSystem.isEmpty {
        let minimumSystem =
            minimumSystem.hasSuffix(".0") ? String(minimumSystem.dropLast(2)) : minimumSystem
        let right = text(
            "需要 macOS \(minimumSystem) 或更高版本 · Requires macOS \(minimumSystem) or later",
            size: 11, weight: .regular, color: Palette.textTertiary, kern: 0.2)
        right.draw(at: CGPoint(x: width - 40 - right.size().width, y: 368))
    }
}

/// 在左上原点的离屏位图里作画；scale 为像素倍率。
func renderImage(scale: Int, draw: () throws -> Void) throws -> CGImage {
    let width = Int(Layout.canvas.width) * scale
    let height = Int(Layout.canvas.height) * scale
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
    else {
        throw ToolError("cannot create a \(width)×\(height) bitmap")
    }
    context.interpolationQuality = .high
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    defer { NSGraphicsContext.restoreGraphicsState() }
    try draw()
    guard let image = context.makeImage() else { throw ToolError("cannot snapshot the bitmap") }
    return image
}

func writeImages(_ images: [(CGImage, Int)], to url: URL, type: UTType) throws {
    guard
        let destination = CGImageDestinationCreateWithURL(
            url as CFURL, type.identifier as CFString, images.count, nil)
    else {
        throw ToolError("cannot create \(url.path)")
    }
    for (image, scale) in images {
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ]
        if type == .tiff {
            properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5]  // LZW
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    }
    guard CGImageDestinationFinalize(destination) else {
        throw ToolError("cannot write \(url.path)")
    }
}

/// 1x 与 2x 两个表示放在同一个 TIFF 里（各带 72/144 DPI），Finder 在 Retina 屏取 2x。
func writeBackground(to url: URL, volumeName: String, minimumSystem: String) throws {
    let images = try [1, 2].map { scale in
        (
            try renderImage(scale: scale) {
                drawBackground(volumeName: volumeName, minimumSystem: minimumSystem)
            }, scale
        )
    }
    try writeImages(images, to: url, type: .tiff)
}

// MARK: - .DS_Store

/// 用 CF 字典而不是 Swift 字典：Swift 的哈希每个进程随机，桥接后的键序会让二进制 plist 逐次不同。
func plist(_ pairs: [(String, Any)]) throws -> Data {
    let dictionary = NSMutableDictionary()
    for (key, value) in pairs { dictionary[key] = value }
    return try PropertyListSerialization.data(
        fromPropertyList: dictionary, format: .binary, options: 0)
}

func iconLocation(_ point: CGPoint) -> Data {
    var data = Data()
    for value in [UInt32(point.x), UInt32(point.y), 0xFFFF_FFFF, 0xFFFF_0000] {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }
    return data
}

func windowBounds() -> String {
    "{{\(Int(Layout.windowOrigin.x)), \(Int(Layout.windowOrigin.y))}, {\(Int(Layout.canvas.width)), \(Int(Layout.canvas.height))}}"
}

func writeDSStore(volume: URL, appName: String) throws {
    let background = volume.appendingPathComponent(Layout.backgroundPath)
    guard FileManager.default.fileExists(atPath: background.path) else {
        throw ToolError("missing \(background.path)")
    }
    let alias = try ClassicAlias.make(forFileAt: background, volumeURL: volume)
    let bookmark = try background.bookmarkData(
        options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    let canvas = Palette.canvas
    let bwsp = try plist([
        ("WindowBounds", windowBounds()),
        ("ShowToolbar", false), ("ShowStatusBar", false), ("ShowSidebar", false),
        ("ShowPathbar", false), ("ShowTabView", false), ("ContainerShowSidebar", false),
        ("PreviewPaneVisibility", false), ("SidebarWidth", 0),
    ])
    let icvp = try plist([
        ("viewOptionsVersion", 1),
        ("backgroundType", 2),
        ("backgroundImageAlias", alias),
        ("backgroundColorRed", Double(canvas.redComponent)),
        ("backgroundColorGreen", Double(canvas.greenComponent)),
        ("backgroundColorBlue", Double(canvas.blueComponent)),
        ("iconSize", Double(Layout.iconSize)),
        ("textSize", Double(Layout.textSize)),
        ("gridSpacing", 100.0), ("gridOffsetX", 0.0), ("gridOffsetY", 0.0),
        ("arrangeBy", "none"), ("labelOnBottom", true),
        ("showIconPreview", false), ("showItemInfo", false),
        ("scrollPositionX", 0.0), ("scrollPositionY", 0.0),
    ])
    let records = [
        DSStoreRecord(name: ".", code: "bwsp", value: .blob(bwsp)),
        DSStoreRecord(name: ".", code: "icvp", value: .blob(icvp)),
        DSStoreRecord(name: ".", code: "pBBk", value: .blob(bookmark)),
        DSStoreRecord(name: ".", code: "vSrn", value: .long(1)),
        DSStoreRecord(name: ".", code: "vstl", value: .type("icnv")),
        DSStoreRecord(name: appName, code: "Iloc", value: .blob(iconLocation(Layout.appCenter))),
        DSStoreRecord(
            name: Layout.applicationsName, code: "Iloc",
            value: .blob(iconLocation(Layout.applicationsCenter))),
    ]
    try DSStore.encode(records).write(to: volume.appendingPathComponent(".DS_Store"))
}

// MARK: - 读回核对

func blob(_ records: [DSStoreRecord], _ name: String, _ code: String) throws -> Data {
    guard let record = records.first(where: { $0.name == name && $0.code == code }) else {
        throw ToolError(".DS_Store has no \(code) record for \"\(name)\"")
    }
    guard case .blob(let data) = record.value else {
        throw ToolError("\(name)/\(code) is not a blob")
    }
    return data
}

func dictionary(_ data: Data, _ label: String) throws -> [String: Any] {
    guard
        let value = try PropertyListSerialization.propertyList(from: data, format: nil)
            as? [String: Any]
    else {
        throw ToolError("\(label) is not a property-list dictionary")
    }
    return value
}

func expect(_ condition: Bool, _ message: @autoclosure () -> String) throws {
    guard condition else { throw ToolError(message()) }
}

func location(_ data: Data, _ name: String) throws -> CGPoint {
    try expect(data.count == 16, "\(name) Iloc is \(data.count) bytes, expected 16")
    let x = data.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    let y = data.dropFirst(4).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    return CGPoint(x: Int(x), y: Int(y))
}

func canonical(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }

func inspect(volume: URL, appName: String) throws {
    let records = try DSStore.decode(Data(contentsOf: volume.appendingPathComponent(".DS_Store")))
    print(
        "ok   .DS_Store decodes: \(records.count) records (\(records.map { "\($0.name)/\($0.code)" }.joined(separator: ", ")))"
    )

    let bwsp = try dictionary(blob(records, ".", "bwsp"), "bwsp")
    try expect(
        bwsp["WindowBounds"] as? String == windowBounds(),
        "bwsp WindowBounds is \(bwsp["WindowBounds"] ?? "missing")")
    for key in ["ShowToolbar", "ShowStatusBar", "ShowSidebar", "ShowPathbar", "ShowTabView"] {
        try expect(bwsp[key] as? Bool == false, "bwsp \(key) is not false")
    }
    print(
        "ok   window \(windowBounds()), metadata requests hidden toolbar/status/sidebar/path/tab bars"
    )

    let icvp = try dictionary(blob(records, ".", "icvp"), "icvp")
    try expect(icvp["backgroundType"] as? Int == 2, "icvp backgroundType is not 2 (picture)")
    try expect(icvp["arrangeBy"] as? String == "none", "icvp arrangeBy is not none")
    try expect(
        icvp["iconSize"] as? Double == Double(Layout.iconSize),
        "icvp iconSize is not \(Layout.iconSize)")
    guard let alias = icvp["backgroundImageAlias"] as? Data else {
        throw ToolError("icvp has no backgroundImageAlias")
    }
    try expect(alias.count >= 150, "backgroundImageAlias is only \(alias.count) bytes")
    let declared = Int(alias[4]) << 8 | Int(alias[5])
    let version = Int(alias[6]) << 8 | Int(alias[7])
    try expect(
        declared == alias.count && version == 2,
        "backgroundImageAlias header: length \(declared)/\(alias.count), version \(version)")
    let fileName = "background.tiff".data(using: .utf16BigEndian)!
    try expect(
        alias.range(of: fileName) != nil, "backgroundImageAlias does not name background.tiff")
    print(
        "ok   icon view: picture background, \(Int(Layout.iconSize)) pt icons, free arrangement; alias v2, \(alias.count) bytes"
    )

    let background = volume.appendingPathComponent(Layout.backgroundPath)
    var stale = false
    let resolved = try URL(
        resolvingBookmarkData: blob(records, ".", "pBBk"), options: [.withoutUI, .withoutMounting],
        relativeTo: nil, bookmarkDataIsStale: &stale)
    try expect(
        canonical(resolved) == canonical(background),
        "pBBk resolves to \(resolved.path), expected \(background.path)")
    print("ok   pBBk bookmark resolves to \(Layout.backgroundPath)")

    guard let source = CGImageSourceCreateWithURL(background as CFURL, nil) else {
        throw ToolError("cannot read \(background.path)")
    }
    let sizes = (0..<CGImageSourceGetCount(source)).compactMap { index -> String? in
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil)
                as? [CFString: Any]
        else { return nil }
        return
            "\(properties[kCGImagePropertyPixelWidth] ?? 0)x\(properties[kCGImagePropertyPixelHeight] ?? 0)"
    }
    let expected = [1, 2].map {
        "\(Int(Layout.canvas.width) * $0)x\(Int(Layout.canvas.height) * $0)"
    }
    try expect(sizes == expected, "background representations are \(sizes), expected \(expected)")
    print("ok   background TIFF representations \(sizes.joined(separator: " + "))")

    for (name, point) in [
        (appName, Layout.appCenter), (Layout.applicationsName, Layout.applicationsCenter),
    ] {
        let actual = try location(blob(records, name, "Iloc"), name)
        try expect(actual == point, "\(name) is at \(actual), expected \(point)")
        let half = Layout.iconSize / 2
        try expect(
            actual.x - half >= 0 && actual.x + half <= Layout.canvas.width && actual.y - half >= 0
                && actual.y + half + 24 <= Layout.visibleHeight,
            "\(name) icon falls outside the visible window")
        print("ok   \(name) at (\(Int(actual.x)), \(Int(actual.y)))")
    }
}

// MARK: - 离屏近似预览（证据用；不是 Finder 实拍）

func writePreview(volume: URL, appName: String, directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let background = volume.appendingPathComponent(Layout.backgroundPath)
    guard let source = CGImageSourceCreateWithURL(background as CFURL, nil),
        let retina = CGImageSourceCreateImageAtIndex(source, CGImageSourceGetCount(source) - 1, nil)
    else {
        throw ToolError("cannot read \(background.path)")
    }
    try writeImages(
        [(retina, 2)], to: directory.appendingPathComponent("dmg-background@2x.png"), type: .png)

    let records = try DSStore.decode(Data(contentsOf: volume.appendingPathComponent(".DS_Store")))
    let items: [(String, String, CGPoint)] = try [
        (
            appName, volume.appendingPathComponent(appName).path,
            location(blob(records, appName, "Iloc"), appName)
        ),
        (
            Layout.applicationsName, "/Applications",
            location(blob(records, Layout.applicationsName, "Iloc"), Layout.applicationsName)
        ),
    ]
    let preview = try renderImage(scale: 2) {
        NSImage(cgImage: retina, size: Layout.canvas).draw(
            in: CGRect(origin: .zero, size: Layout.canvas))
        for (label, path, center) in items {
            let icon = NSWorkspace.shared.icon(forFile: path)
            let half = Layout.iconSize / 2
            icon.draw(
                in: CGRect(
                    x: center.x - half, y: center.y - half, width: Layout.iconSize,
                    height: Layout.iconSize),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let name = text(
                (label as NSString).deletingPathExtension, size: Layout.textSize, weight: .regular,
                color: Palette.textPrimary)
            name.draw(at: CGPoint(x: center.x - name.size().width / 2, y: center.y + half + 4))
        }
        // 标出保留给 Finder 窗口栏之外的安全区下沿。
        NSColor(srgbRed: 1, green: 0.3, blue: 0.37, alpha: 0.35).setFill()
        CGRect(x: 0, y: Layout.visibleHeight, width: Layout.canvas.width, height: 0.5).fill()
    }
    try writeImages(
        [(preview, 2)], to: directory.appendingPathComponent("dmg-preview@2x.png"), type: .png)
    print("ok   evidence: \(directory.path)/dmg-background@2x.png, dmg-preview@2x.png")
}

@main
enum DMGLayoutTool {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            switch (arguments.first, arguments.count) {
            case ("background", 4):
                try writeBackground(
                    to: URL(fileURLWithPath: arguments[1]), volumeName: arguments[2],
                    minimumSystem: arguments[3])
            case ("ds-store", 3):
                try writeDSStore(
                    volume: URL(fileURLWithPath: arguments[1], isDirectory: true),
                    appName: arguments[2])
            case ("inspect", 3):
                try inspect(
                    volume: URL(fileURLWithPath: arguments[1], isDirectory: true),
                    appName: arguments[2])
            case ("preview", 4):
                try writePreview(
                    volume: URL(fileURLWithPath: arguments[1], isDirectory: true),
                    appName: arguments[2],
                    directory: URL(fileURLWithPath: arguments[3], isDirectory: true))
            default:
                throw ToolError(
                    "usage: dmg-layout background <out.tiff> <volume-name> <min-macos> | ds-store <mount> <app> | inspect <mount> <app> | preview <mount> <app> <dir>"
                )
            }
        } catch {
            FileHandle.standardError.write(Data("dmg-layout: \(error)\n".utf8))
            exit(1)
        }
    }
}
