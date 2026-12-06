import HalcyonUI
import SwiftUI

struct BatterySymbolChoice: Equatable {
    let name: String
    let isCharging: Bool

    static func select(percent: Double?, chargeStatus: ChargeStatus) -> BatterySymbolChoice {
        let name: String
        if let percent, percent.isFinite, (0...100).contains(percent) {
            switch percent {
            case 87.5...:
                name = "battery.100percent"
            case 62.5..<87.5:
                name = "battery.75percent"
            case 37.5..<62.5:
                name = "battery.50percent"
            case 12.5..<37.5:
                name = "battery.25percent"
            default:
                name = "battery.0percent"
            }
        } else {
            name = "battery.0percent"
        }

        return BatterySymbolChoice(name: name, isCharging: chargeStatus == .charging)
    }
}

struct BatterySymbolIcon: View {
    let choice: BatterySymbolChoice
    let size: CGFloat
    let batteryTint: Color

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: choice.name)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(batteryTint)

            if choice.isCharging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: max(7, size * 0.58), weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.statusNormal)
                    .offset(x: size * 0.12, y: -size * 0.12)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
