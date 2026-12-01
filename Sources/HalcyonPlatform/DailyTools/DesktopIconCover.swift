import AppKit
import CoreGraphics
import Darwin
import ImageIO
import UniformTypeIdentifiers

@MainActor
package final class DesktopIconCover: DailyTemporaryEffectSystem {
    private struct FileRevision: Hashable {
        let url: URL
        private let device: dev_t
        private let inode: ino_t
        private let size: off_t
        private let modifiedSeconds: Int
        private let modifiedNanoseconds: Int
        private let changedSeconds: Int
        private let changedNanoseconds: Int

        init?(url: URL) {
            let path = url.path
            var entry = stat()
            guard stat(path, &entry) == 0,
                  entry.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                  entry.st_size > 0,
                  entry.st_flags & UInt32(SF_DATALESS) == 0,
                  access(path, R_OK) == 0 else { return nil }
            self.url = url
            device = entry.st_dev
            inode = entry.st_ino
            size = entry.st_size
            modifiedSeconds = entry.st_mtimespec.tv_sec
            modifiedNanoseconds = entry.st_mtimespec.tv_nsec
            changedSeconds = entry.st_ctimespec.tv_sec
            changedNanoseconds = entry.st_ctimespec.tv_nsec
        }
    }

    private struct ImageInfo: Equatable {
        let pixelSize: CGSize
        let hasAlpha: Bool
    }

    private struct Inspection {
        let source: CGImageSource
        let info: ImageInfo
    }

    private struct Configuration: Equatable {
        let desktopURL: URL
        let file: FileRevision
        let image: ImageInfo
        let frame: CGRect
        let backingScale: CGFloat
        let scaling: NSImageScaling
        let allowsClipping: Bool
        let fillColor: NSColor?
        let imageRect: CGRect
        let maximumPixelSize: Int
    }

    private struct Cover {
        let configuration: Configuration
        let window: CoverPanel
        let raster: CGImage
    }

    private var covers: [CGDirectDisplayID: Cover] = [:]

    package init() {}

    package var hasResources: Bool { !covers.isEmpty }

    package func readIsActive() throws -> Bool {
        let (configurations, _) = try readConfigurations()
        return coversMatch(configurations)
    }

    package func enable(for _: TimeInterval?) throws {
        try reconcile()
    }

    package func disable() throws {
        closeCovers()
    }

    package func refresh() throws {
        guard hasResources else { return }
        try reconcile()
    }

    private func coversMatch(_ configurations: [CGDirectDisplayID: Configuration]) -> Bool {
        covers.count == configurations.count && configurations.allSatisfy { id, configuration in
            guard let cover = covers[id] else { return false }
            return cover.configuration == configuration && cover.window.isVisible && cover.window.frame == configuration.frame
        }
    }

    private func reconcile() throws {
        var next: [CGDirectDisplayID: Cover] = [:]
        do {
            let (configurations, inspections) = try readConfigurations()
            guard !coversMatch(configurations) else { return }
            let level = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            guard level < NSWindow.Level.normal.rawValue else { throw Self.coverUnavailable }

            // Prepare the entire new set before showing anything. Reuse exact matches and
            // share a raster when two displays need the same file at the same resolution.
            for (id, configuration) in configurations {
                if let cover = covers[id], cover.configuration == configuration, cover.window.frame == configuration.frame {
                    next[id] = cover
                    continue
                }
                let raster = try cachedRaster(for: configuration, in: covers)
                    ?? cachedRaster(for: configuration, in: next)
                    ?? Self.decode(configuration, source: inspections[configuration.file]?.source)
                if configuration.fillColor == nil {
                    switch raster.alphaInfo {
                    case .none, .noneSkipFirst, .noneSkipLast: break
                    default: throw Self.fillUnavailable
                    }
                }
                let window = Self.makeWindow(configuration, raster: raster, level: level)
                next[id] = Cover(configuration: configuration, window: window, raster: raster)
            }

            for cover in next.values where !cover.window.isVisible {
                cover.window.orderFrontRegardless()
            }
            guard next.values.allSatisfy({ $0.window.isVisible && $0.window.frame == $0.configuration.frame }) else {
                throw Self.coverUnavailable
            }
            for (id, cover) in covers where next[id]?.window !== cover.window {
                cover.window.close()
            }
            covers = next
        } catch {
            for (id, cover) in next where covers[id]?.window !== cover.window {
                cover.window.close()
            }
            closeCovers()
            throw error
        }
    }

    private func closeCovers() {
        for cover in covers.values {
            cover.window.close()
        }
        covers.removeAll(keepingCapacity: false)
    }

    private func cachedRaster(for configuration: Configuration, in set: [CGDirectDisplayID: Cover]) -> CGImage? {
        set.values.first {
            $0.configuration.file == configuration.file
                && $0.configuration.maximumPixelSize == configuration.maximumPixelSize
        }?.raster
    }

    private func readConfigurations() throws -> ([CGDirectDisplayID: Configuration], [FileRevision: Inspection]) {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { throw Self.settingsUnavailable }
        let workspace = NSWorkspace.shared
        var configurations: [CGDirectDisplayID: Configuration] = [:]
        var inspections: [FileRevision: Inspection] = [:]
        for screen in screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let url = workspace.desktopImageURL(for: screen),
                  let options = workspace.desktopImageOptions(for: screen) else { throw Self.settingsUnavailable }
            let id = number.uint32Value
            let file = try Self.localFile(url)
            let info: ImageInfo
            if let existing = covers.values.first(where: { $0.configuration.file == file }) {
                info = existing.configuration.image
            } else if let inspected = inspections[file] {
                info = inspected.info
            } else {
                let inspected = try Self.inspect(file)
                inspections[file] = inspected
                info = inspected.info
            }
            configurations[id] = try Self.configuration(
                url: url, file: file, image: info, frame: screen.frame,
                backingScale: screen.backingScaleFactor, options: options
            )
        }
        return (configurations, inspections)
    }

    private static func localFile(_ url: URL) throws -> FileRevision {
        guard url.isFileURL else { throw imageUnavailable }
        if let host = url.host(percentEncoded: false), !host.isEmpty,
           host.caseInsensitiveCompare("localhost") != .orderedSame {
            throw imageUnavailable
        }
        let original = url.standardizedFileURL
        guard !isManagedOrProtected(original) else { throw imageUnavailable }
        let resolved = original.resolvingSymlinksInPath()
        guard resolved == original || !isManagedOrProtected(resolved),
              let volume = try? resolved.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey]),
              volume.volumeIsLocal == true, volume.volumeIsInternal == true,
              let file = FileRevision(url: resolved) else { throw imageUnavailable }
        return file
    }

    private static let homePath = FileManager.default.homeDirectoryForCurrentUser
        .standardizedFileURL.pathComponents.map { $0.lowercased() }

    private static func isManagedOrProtected(_ url: URL) -> Bool {
        // NSWorkspace does not expose a public way to distinguish dynamic wallpapers
        // from their still proxies. Reject known proxy paths before inspecting the image.
        let path = url.pathComponents.map { $0.lowercased() }
        if path.starts(with: ["/", "library", "apple"])
            || path.starts(with: ["/", "private", "var", "folders"]) || path.starts(with: ["/", "volumes"])
            || path.contains(where: {
                $0 == "defaultdesktop" || $0.hasPrefix("defaultdesktop.")
                    || $0.hasPrefix("com.apple.wallpaper") || $0 == "com.apple.idleassetsd"
                    || $0 == "idleassetsd" || $0.hasSuffix(".photoslibrary")
            }) { return true }
        if path.starts(with: ["/", "system"]) {
            // Only direct files in the built-in desktop pictures directory are
            // candidates; ImageIO still has to verify a supported single image.
            return path.count != 5 || !path.starts(with: ["/", "system", "library", "desktop pictures"])
        }
        let homeFolder = path.starts(with: homePath) ? path.dropFirst(homePath.count).first
            : path.starts(with: ["/", "users"]) ? path.dropFirst(3).first : nil
        switch homeFolder {
        case "desktop", "documents", "downloads", "library", ".trash": return true
        default: return false
        }
    }

    private static func inspect(_ file: FileRevision) throws -> Inspection {
        guard let source = openImageSource(file), CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int, height > 0 else {
            throw imageUnavailable
        }
        switch type {
        case UTType.jpeg.identifier, UTType.png.identifier, UTType.tiff.identifier, UTType.bmp.identifier:
            break
        case UTType.heic.identifier, UTType.heif.identifier:
            if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
                var dynamicWallpaper = false
                CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { _, tag in
                    dynamicWallpaper = (CGImageMetadataTagCopyNamespace(tag) as String?) == "http://ns.apple.com/namespace/1.0/"
                    return !dynamicWallpaper
                }
                guard !dynamicWallpaper else { throw imageUnavailable }
            }
        default:
            throw imageUnavailable
        }
        let orientation = properties[kCGImagePropertyOrientation as String] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        let size = CGSize(width: rotated ? height : width, height: rotated ? width : height)
        let hasAlpha = properties[kCGImagePropertyHasAlpha as String] as? Bool ?? false
        return Inspection(source: source, info: ImageInfo(pixelSize: size, hasAlpha: hasAlpha))
    }

    private static func openImageSource(_ file: FileRevision) -> CGImageSource? {
        CGImageSourceCreateWithURL(file.url as CFURL, [kCGImageSourceShouldCache as String: false] as CFDictionary)
    }

    private static func configuration(
        url: URL, file: FileRevision, image: ImageInfo, frame: CGRect, backingScale: CGFloat,
        options: [NSWorkspace.DesktopImageOptionKey: Any]
    ) throws -> Configuration {
        let scaling: NSImageScaling
        if let value = options[.imageScaling] {
            guard let number = value as? NSNumber, let mode = NSImageScaling(rawValue: number.uintValue) else {
                throw scalingUnavailable
            }
            scaling = mode
        } else {
            scaling = .scaleProportionallyUpOrDown
        }
        let allowsClipping = scaling == .scaleProportionallyUpOrDown
            && ((options[.allowClipping] as? NSNumber)?.boolValue ?? false)
        let fillColor = (options[.fillColor] as? NSColor)?.usingColorSpace(.genericRGB)?.withAlphaComponent(1)
        let pixels = image.pixelSize
        let size: CGSize
        switch scaling {
        case .scaleProportionallyUpOrDown:
            let horizontal = frame.width / pixels.width
            let vertical = frame.height / pixels.height
            if horizontal == vertical {
                size = frame.size
            } else if (horizontal < vertical) != allowsClipping {
                size = CGSize(width: frame.width, height: pixels.height * horizontal)
            } else {
                size = CGSize(width: pixels.width * vertical, height: frame.height)
            }
        case .scaleAxesIndependently:
            size = frame.size
        case .scaleNone:
            // Layout is in points; unscaled image pixels map to backing pixels.
            size = CGSize(width: pixels.width / backingScale, height: pixels.height / backingScale)
        case .scaleProportionallyDown:
            // NSWorkspace documents this mode as unsupported.
            throw scalingUnavailable
        @unknown default:
            throw scalingUnavailable
        }
        if fillColor == nil && (image.hasAlpha || size.width < frame.width || size.height < frame.height) {
            // The public API does not identify its default fill color. Do not guess.
            throw fillUnavailable
        }
        let rasterScale = min(1, max(size.width / pixels.width, size.height / pixels.height) * backingScale)
        guard let maxPixels = Int(exactly: max(1, ceil(max(pixels.width, pixels.height) * rasterScale))) else {
            throw imageUnavailable
        }
        let imageRect = CGRect(
            x: (frame.width - size.width) / 2, y: (frame.height - size.height) / 2,
            width: size.width, height: size.height
        )
        return Configuration(
            desktopURL: url, file: file, image: image, frame: frame, backingScale: backingScale,
            scaling: scaling, allowsClipping: allowsClipping, fillColor: fillColor,
            imageRect: imageRect, maximumPixelSize: maxPixels
        )
    }

    private static func decode(_ configuration: Configuration, source: CGImageSource?) throws -> CGImage {
        let options: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: configuration.maximumPixelSize,
            kCGImageSourceShouldCache as String: true,
            kCGImageSourceShouldCacheImmediately as String: true,
        ]
        guard let source = source ?? openImageSource(configuration.file),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              FileRevision(url: configuration.file.url) == configuration.file else { throw imageUnavailable }
        return image
    }

    private static func makeWindow(_ configuration: Configuration, raster: CGImage, level: Int) -> CoverPanel {
        let window = CoverPanel(
            contentRect: configuration.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true
        )
        window.level = NSWindow.Level(rawValue: level)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.animationBehavior = .none
        window.hidesOnDeactivate = false
        window.canHide = false
        window.ignoresMouseEvents = true
        window.isMovable = false
        window.isExcludedFromWindowsMenu = true
        window.isReleasedWhenClosed = false
        window.isOpaque = true
        window.hasShadow = false
        window.setAccessibilityElement(false)
        window.contentView = WallpaperView(
            frame: CGRect(origin: .zero, size: configuration.frame.size),
            raster: raster, imageRect: configuration.imageRect, fillColor: configuration.fillColor
        )
        window.setFrame(configuration.frame, display: false)
        return window
    }

    private static var settingsUnavailable: DailyToolsPlatformError {
        .unavailable(String(localized: "无法读取所有屏幕的桌面壁纸设置。"))
    }

    private static var imageUnavailable: DailyToolsPlatformError {
        .unavailable(String(localized: "桌面图标遮罩仅支持可读取的本地静态单图壁纸。"))
    }

    private static var scalingUnavailable: DailyToolsPlatformError {
        .unavailable(String(localized: "无法确认当前壁纸的缩放方式。"))
    }

    private static var fillUnavailable: DailyToolsPlatformError {
        .unavailable(String(localized: "无法确认壁纸留白或透明区域的底色。"))
    }

    private static var coverUnavailable: DailyToolsPlatformError {
        .unavailable(String(localized: "无法在所有屏幕上显示桌面图标遮罩。"))
    }
}

private final class CoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private final class WallpaperView: NSView {
    private let image: NSImage
    private let imageRect: CGRect
    private let fillColor: NSColor?

    init(frame: NSRect, raster: CGImage, imageRect: CGRect, fillColor: NSColor?) {
        image = NSImage(cgImage: raster, size: .zero)
        self.imageRect = imageRect
        self.fillColor = fillColor
        super.init(frame: frame)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { return nil }

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if let fillColor {
            fillColor.setFill()
            NSBezierPath(rect: dirtyRect).fill()
        }
        image.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1)
    }
}
