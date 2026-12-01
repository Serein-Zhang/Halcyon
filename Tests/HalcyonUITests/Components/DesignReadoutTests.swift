import AppKit
import SwiftUI
import Testing

@testable import HalcyonUI

@MainActor
@Test func compactReadoutShrinksIntoANarrowColumnWhileStandardKeepsItsWidth() {
    let slot = CGSize(width: 78, height: 60)
    func fitted(_ fit: DesignReadout.Fit) -> CGSize {
        NSHostingController(
            rootView: DesignReadout(
                label: "实际转速", value: "5,757", unit: "RPM", size: 22, fit: fit)
        ).sizeThatFits(in: slot)
    }
    #expect(fitted(.standard).width > slot.width)
    #expect(fitted(.compact).width <= slot.width)
}

@Test func unknownReadoutSpeaksANoReadingPhraseInsteadOfTheDash() {
    let unknown = DesignReadout.spokenValue(nil)
    #expect(!unknown.isEmpty)
    #expect(!unknown.contains("—"))
    #expect(!unknown.contains("-"))
    #expect(DesignReadout.spokenValue("1,200") == "1,200")
}
