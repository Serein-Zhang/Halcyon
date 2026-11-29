import AppKit
import Testing

@testable import HalcyonUI

@Test @MainActor
func cachedWidthsMatchDirectMeasurement() {
    let fonts = [
        NSFont.instrumentDigits(size: 30, weight: .semibold),
        NSFont.instrumentDigits(size: 12, weight: .regular),
        NSFont.systemFont(ofSize: 13),
    ]
    for font in fonts {
        for text in ["0", "7", ".", "-", "—", "°C", "RPM", "%", "温"] {
            let expected = (text as NSString).size(withAttributes: [.font: font]).width
            // 第一次未命中、第二次命中，两次都必须与直接测量一致。
            #expect(TextWidthCache.width(of: text, font: font) == expected)
            #expect(TextWidthCache.width(of: text, font: font) == expected)
        }
    }
}

@Test @MainActor
func widthCacheStaysBounded() {
    let font = NSFont.systemFont(ofSize: 11)
    for index in 0..<(TextWidthCache.limit * 2) {
        _ = TextWidthCache.width(of: "w\(index)", font: font)
        #expect(TextWidthCache.count <= TextWidthCache.limit)
    }
}
