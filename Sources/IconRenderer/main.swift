import Brand
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum RendererError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): message
        }
    }
}

func render(size: Int, to url: URL) throws {
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        throw RendererError.message("Unable to create image context.")
    }

    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    context.translateBy(x: 0, y: 1024)
    context.scaleBy(x: 1, y: -1)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: tile).cgPath
    context.addPath(tilePath)
    context.setFillColor(BrandMark.paper)
    context.fillPath()

    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    context.addPath(tilePath)
    context.setStrokeColor(BrandMark.edge)
    context.setLineWidth(8)
    context.strokePath()
    context.restoreGState()

    context.addPath(BrandMark.glyphPath(inTile: tile))
    context.setFillColor(BrandMark.ink)
    context.fillPath()

    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw RendererError.message("Unable to create PNG: \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw RendererError.message("Unable to write PNG: \(url.path)")
    }
}

func run() throws {
    guard CommandLine.arguments.count == 2 else {
        throw RendererError.message("Usage: IconRenderer <output.icns>")
    }
    let bounds = BrandMark.glyphPath(inTile: CGRect(x: 0, y: 0, width: 1, height: 1)).boundingBoxOfPath
    let expected = BrandMark.glyphBoundsInTile
    guard abs(bounds.minX - expected.minX) < 0.001,
          abs(bounds.minY - expected.minY) < 0.001,
          abs(bounds.maxX - expected.maxX) < 0.001,
          abs(bounds.maxY - expected.maxY) < 0.001 else {
        throw RendererError.message("Glyph bounds \(bounds) do not match \(expected).")
    }

    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let iconset = temporary.appendingPathComponent("AppIcon.iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temporary) }

    let images: [(String, Int)] = [
        ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
    ]
    for (name, size) in images {
        try render(size: size, to: iconset.appendingPathComponent(name))
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconset.path, "-o", CommandLine.arguments[1]]
    try process.run()
    process.waitUntilExit()
    guard process.terminationReason == .exit && process.terminationStatus == 0 else {
        throw RendererError.message("iconutil failed with status \(process.terminationStatus).")
    }
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
