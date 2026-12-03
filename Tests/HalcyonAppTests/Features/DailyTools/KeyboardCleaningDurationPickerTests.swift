import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp

@MainActor
@Suite
struct KeyboardCleaningDurationPickerTests {
    @Test
    func validTypingUpdatesTheBoundDurationBeforeSubmitOrBlur() {
        let state = InputState(seconds: 30)
        let input = KeyboardCleaningDurationEditor.inputBinding(
            text: state.textBinding, seconds: state.secondsBinding)

        input.wrappedValue = "45"

        #expect(input.wrappedValue == "45")
        #expect(state.secondsBinding.wrappedValue == 45)
    }

    @Test
    func invalidTypingKeepsTheLastDurationAndRestoresItOnCommit() {
        let state = InputState(seconds: 45)
        let input = KeyboardCleaningDurationEditor.inputBinding(
            text: state.textBinding, seconds: state.secondsBinding)

        input.wrappedValue = ""
        #expect(state.secondsBinding.wrappedValue == 45)
        #expect(input.wrappedValue.isEmpty)

        KeyboardCleaningDurationEditor.normalize(
            text: state.textBinding, seconds: state.secondsBinding)
        #expect(state.secondsBinding.wrappedValue == 45)
        #expect(input.wrappedValue == "45")

        input.wrappedValue = "not a number"
        #expect(state.secondsBinding.wrappedValue == 45)
        #expect(input.wrappedValue == "not a number")

        KeyboardCleaningDurationEditor.normalize(
            text: state.textBinding, seconds: state.secondsBinding)
        #expect(state.secondsBinding.wrappedValue == 45)
        #expect(input.wrappedValue == "45")
    }

    @Test
    func numericTypingKeepsItsTextWhileApplyingThePublishedBounds() {
        let state = InputState(seconds: 30)
        let input = KeyboardCleaningDurationEditor.inputBinding(
            text: state.textBinding, seconds: state.secondsBinding)

        input.wrappedValue = "4"
        #expect(input.wrappedValue == "4")
        #expect(state.secondsBinding.wrappedValue == KeyboardCleaningDuration.minimum)

        input.wrappedValue = "700"
        #expect(input.wrappedValue == "700")
        #expect(state.secondsBinding.wrappedValue == KeyboardCleaningDuration.maximum)

        KeyboardCleaningDurationEditor.normalize(
            text: state.textBinding, seconds: state.secondsBinding)
        #expect(input.wrappedValue == "600")
        #expect(state.secondsBinding.wrappedValue == KeyboardCleaningDuration.maximum)
    }

    @MainActor
    private final class InputState {
        var seconds: TimeInterval
        var text: String

        init(seconds: TimeInterval) {
            self.seconds = seconds
            text = String(Int(seconds))
        }

        var secondsBinding: Binding<TimeInterval> {
            Binding(get: { self.seconds }, set: { self.seconds = $0 })
        }

        var textBinding: Binding<String> {
            Binding(get: { self.text }, set: { self.text = $0 })
        }
    }
}
