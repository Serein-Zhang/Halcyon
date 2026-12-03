import Foundation
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct KeyboardCleaningDurationPicker: View {
    @Binding private var seconds: TimeInterval
    @State private var choice: KeyboardCleaningChoice
    @State private var secondsInput: String
    @FocusState private var secondsInputFocused: Bool

    init(seconds: Binding<TimeInterval>) {
        _seconds = seconds
        let initialSeconds = KeyboardCleaningDuration.clamped(seconds.wrappedValue)
        if KeyboardCleaningDuration.presets.contains(initialSeconds) {
            _choice = State(initialValue: .preset(initialSeconds))
        } else {
            _choice = State(initialValue: .custom)
        }
        _secondsInput = State(initialValue: String(Int(initialSeconds)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            SegmentedControl(
                String(localized: "键盘清洁时长"),
                options: KeyboardCleaningDuration.presets.map {
                    .init(
                        DailyToolsPreferences.durationTitle(seconds: $0),
                        value: KeyboardCleaningChoice.preset($0))
                } + [.init(String(localized: "自定义"), value: .custom)],
                selection: $choice)
                .frame(maxWidth: 380)

            if choice == .custom {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    TextField(
                        String(localized: "秒"),
                        text: KeyboardCleaningDurationEditor.inputBinding(
                            text: $secondsInput, seconds: $seconds))
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .padding(.horizontal, DesignTokens.Spacing.x2)
                        .frame(width: 72, height: 28)
                        .background(DesignTokens.Colors.hoverFill)
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
                        .overlay {
                            RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
                                .stroke(DesignTokens.Colors.hairline, lineWidth: 1)
                        }
                        .focused($secondsInputFocused)
                        .onSubmit(normalizeInput)
                        .accessibilityLabel(String(localized: "键盘清洁时长（秒）"))
                        .accessibilityValue(String(localized: "\(secondsInput) 秒"))
                        .accessibilityHint(String(localized: "输入 10 到 600 之间的秒数。"))

                    Text(String(localized: "秒"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .accessibilityHidden(true)

                    Stepper(
                        value: stepperValue,
                        in: KeyboardCleaningDuration.minimum...KeyboardCleaningDuration.maximum,
                        step: 5)
                    {
                        Text(String(localized: "调整时长"))
                    }
                    .accessibilityLabel(String(localized: "调整键盘清洁时长"))
                    .accessibilityValue(DailyToolsPreferences.durationTitle(seconds: seconds))
                    .accessibilityHint(String(localized: "每次增加或减少 5 秒。"))
                }

                Text(String(localized: "可设 10 秒到 10 分钟。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: choice) { selected in
            switch selected {
            case .preset(let value):
                seconds = KeyboardCleaningDuration.clamped(value)
                secondsInput = String(Int(seconds))
            case .custom:
                secondsInput = String(Int(KeyboardCleaningDuration.clamped(seconds)))
            }
        }
        .onChange(of: seconds) { value in
            let normalized = KeyboardCleaningDuration.clamped(value)
            if normalized != value { seconds = normalized }
            if !secondsInputFocused {
                secondsInput = String(Int(normalized))
            }
            if case .preset(let selected) = choice, selected != normalized {
                choice = choice(for: normalized)
            }
        }
        .onChange(of: secondsInputFocused) { focused in
            if !focused { normalizeInput() }
        }
        .onAppear {
            let normalized = KeyboardCleaningDuration.clamped(seconds)
            if normalized != seconds { seconds = normalized }
            secondsInput = String(Int(normalized))
            choice = choice(for: normalized)
        }
    }

    private var stepperValue: Binding<Double> {
        Binding(
            get: { KeyboardCleaningDuration.clamped(seconds) },
            set: { value in
                seconds = KeyboardCleaningDuration.clamped(value)
                secondsInput = String(Int(seconds))
            })
    }

    private func normalizeInput() {
        KeyboardCleaningDurationEditor.normalize(
            text: $secondsInput, seconds: $seconds)
    }

    private func choice(for seconds: TimeInterval) -> KeyboardCleaningChoice {
        KeyboardCleaningDuration.presets.contains(seconds) ? .preset(seconds) : .custom
    }
}

enum KeyboardCleaningDurationEditor {
    static func inputBinding(
        text: Binding<String>,
        seconds: Binding<TimeInterval>
    ) -> Binding<String> {
        Binding(
            get: { text.wrappedValue },
            set: { value in
                text.wrappedValue = value
                guard let parsed = Double(value), parsed.isFinite else { return }
                seconds.wrappedValue = KeyboardCleaningDuration.clamped(parsed)
            })
    }

    static func normalize(text: Binding<String>, seconds: Binding<TimeInterval>) {
        guard let parsed = Double(text.wrappedValue), parsed.isFinite else {
            let normalized = KeyboardCleaningDuration.clamped(seconds.wrappedValue)
            if normalized != seconds.wrappedValue { seconds.wrappedValue = normalized }
            text.wrappedValue = String(Int(normalized))
            return
        }
        let normalized = KeyboardCleaningDuration.clamped(parsed)
        seconds.wrappedValue = normalized
        text.wrappedValue = String(Int(normalized))
    }
}

private enum KeyboardCleaningChoice: Hashable {
    case preset(TimeInterval)
    case custom
}
