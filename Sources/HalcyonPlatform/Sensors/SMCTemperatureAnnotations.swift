// Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//
// Derived only from the MIT-licensed generation lists in exelban/stats
// `Modules/Sensors/values.swift`, pinned at commit
// ff571682e1c1308bf0bb991fc22e0a824e4a2a5a:
// https://github.com/exelban/stats/blob/ff571682e1c1308bf0bb991fc22e0a824e4a2a5a/Modules/Sensors/values.swift
// License: https://github.com/exelban/stats/blob/ff571682e1c1308bf0bb991fc22e0a824e4a2a5a/LICENSE
//
// MIT License
// Copyright (c) 2019 Serhiy Mytrovtsiy
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
import Foundation

/// Fixed, model-specific labels for the SMC temperature keys documented by Stats.
///
/// These lists describe only the `m1Gen` through `m5Gen` source tables. A chip brand
/// must be recognized exactly; unknown generations and unsupported variants intentionally
/// produce no labels instead of inheriting another generation's mapping.
struct SMCTemperatureAnnotations {
    struct Label: Equatable, Sendable {
        let name: String
        let group: TemperatureSensorGroup
    }
    private enum LabelName {
        case efficiencyCore(Int)
        case performanceCore(Int)
        case superCore(Int)
        case gpu(Int)
        case memory(Int)
        case memoryProximity(Int)

        var localized: String {
            switch self {
            case .efficiencyCore(let index):
                return String(localized: "CPU 能效核 \(index)")
            case .performanceCore(let index):
                return String(localized: "CPU 性能核 \(index)")
            case .superCore(let index):
                return String(localized: "CPU 超级核 \(index)")
            case .gpu(let index):
                return String(localized: "GPU \(index)")
            case .memory(let index):
                return String(localized: "内存 \(index)")
            case .memoryProximity(let index):
                return String(localized: "内存邻近 \(index)")
            }
        }
    }

    private enum Family {
        case m1
        case m2
        case m3
        case m4
        case m5
    }

    private let labels: [String: Label]
    private let orderedKeys: [String]

    /// Keys with verified labels for this exact chip family, in stable lexical order.
    var keys: [String] { orderedKeys }

    init(chipBrand: String) {
        guard let family = Self.family(for: chipBrand) else {
            labels = [:]
            orderedKeys = []
            return
        }

        let entries: [(key: String, name: LabelName, group: TemperatureSensorGroup)]
        switch family {
        case .m1:
            entries = [
                ("Tp09", .efficiencyCore(1), .cpu),
                ("Tp0T", .efficiencyCore(2), .cpu),
                ("Tp01", .performanceCore(1), .cpu),
                ("Tp05", .performanceCore(2), .cpu),
                ("Tp0D", .performanceCore(3), .cpu),
                ("Tp0H", .performanceCore(4), .cpu),
                ("Tp0L", .performanceCore(5), .cpu),
                ("Tp0P", .performanceCore(6), .cpu),
                ("Tp0X", .performanceCore(7), .cpu),
                ("Tp0b", .performanceCore(8), .cpu),
                ("Tg05", .gpu(1), .gpu),
                ("Tg0D", .gpu(2), .gpu),
                ("Tg0L", .gpu(3), .gpu),
                ("Tg0T", .gpu(4), .gpu),
                ("Tm02", .memory(1), .other),
                ("Tm06", .memory(2), .other),
                ("Tm08", .memory(3), .other),
                ("Tm09", .memory(4), .other),
            ]
        case .m2:
            entries = [
                ("Tp1h", .efficiencyCore(1), .cpu),
                ("Tp1t", .efficiencyCore(2), .cpu),
                ("Tp1p", .efficiencyCore(3), .cpu),
                ("Tp1l", .efficiencyCore(4), .cpu),
                ("Tp01", .performanceCore(1), .cpu),
                ("Tp05", .performanceCore(2), .cpu),
                ("Tp09", .performanceCore(3), .cpu),
                ("Tp0D", .performanceCore(4), .cpu),
                ("Tp0X", .performanceCore(5), .cpu),
                ("Tp0b", .performanceCore(6), .cpu),
                ("Tp0f", .performanceCore(7), .cpu),
                ("Tp0j", .performanceCore(8), .cpu),
                ("Tg0f", .gpu(1), .gpu),
                ("Tg0j", .gpu(2), .gpu),
            ]
        case .m3:
            entries = [
                ("Te05", .efficiencyCore(1), .cpu),
                ("Te0L", .efficiencyCore(2), .cpu),
                ("Te0P", .efficiencyCore(3), .cpu),
                ("Te0S", .efficiencyCore(4), .cpu),
                ("Tf04", .performanceCore(1), .cpu),
                ("Tf09", .performanceCore(2), .cpu),
                ("Tf0A", .performanceCore(3), .cpu),
                ("Tf0B", .performanceCore(4), .cpu),
                ("Tf0D", .performanceCore(5), .cpu),
                ("Tf0E", .performanceCore(6), .cpu),
                ("Tf44", .performanceCore(7), .cpu),
                ("Tf49", .performanceCore(8), .cpu),
                ("Tf4A", .performanceCore(9), .cpu),
                ("Tf4B", .performanceCore(10), .cpu),
                ("Tf4D", .performanceCore(11), .cpu),
                ("Tf4E", .performanceCore(12), .cpu),
                ("Tf14", .gpu(1), .gpu),
                ("Tf18", .gpu(2), .gpu),
                ("Tf19", .gpu(3), .gpu),
                ("Tf1A", .gpu(4), .gpu),
                ("Tf24", .gpu(5), .gpu),
                ("Tf28", .gpu(6), .gpu),
                ("Tf29", .gpu(7), .gpu),
                ("Tf2A", .gpu(8), .gpu),
            ]
        case .m4:
            entries = [
                ("Te05", .efficiencyCore(1), .cpu),
                ("Te0S", .efficiencyCore(2), .cpu),
                ("Te09", .efficiencyCore(3), .cpu),
                ("Te0H", .efficiencyCore(4), .cpu),
                ("Tp01", .performanceCore(1), .cpu),
                ("Tp05", .performanceCore(2), .cpu),
                ("Tp09", .performanceCore(3), .cpu),
                ("Tp0D", .performanceCore(4), .cpu),
                ("Tp0V", .performanceCore(5), .cpu),
                ("Tp0Y", .performanceCore(6), .cpu),
                ("Tp0b", .performanceCore(7), .cpu),
                ("Tp0e", .performanceCore(8), .cpu),
                ("Tg0K", .gpu(3), .gpu),
                ("Tg0L", .gpu(4), .gpu),
                ("Tg0d", .gpu(5), .gpu),
                ("Tg0e", .gpu(6), .gpu),
                ("Tg0j", .gpu(7), .gpu),
                ("Tg0k", .gpu(8), .gpu),
                ("Tm0p", .memoryProximity(1), .other),
                ("Tm1p", .memoryProximity(2), .other),
                ("Tm2p", .memoryProximity(3), .other),
            ]
        case .m5:
            entries = [
                ("Tp00", .superCore(1), .cpu),
                ("Tp04", .superCore(2), .cpu),
                ("Tp08", .superCore(3), .cpu),
                ("Tp0C", .superCore(4), .cpu),
                ("Tp0G", .superCore(5), .cpu),
                ("Tp0K", .superCore(6), .cpu),
                ("Tp0O", .performanceCore(1), .cpu),
                ("Tp0R", .performanceCore(2), .cpu),
                ("Tp0U", .performanceCore(3), .cpu),
                ("Tp0X", .performanceCore(4), .cpu),
                ("Tp0a", .performanceCore(5), .cpu),
                ("Tp0d", .performanceCore(6), .cpu),
                ("Tp0g", .performanceCore(7), .cpu),
                ("Tp0j", .performanceCore(8), .cpu),
                ("Tp0m", .performanceCore(9), .cpu),
                ("Tp0p", .performanceCore(10), .cpu),
                ("Tp0u", .performanceCore(11), .cpu),
                ("Tp0y", .performanceCore(12), .cpu),
                ("Tg0U", .gpu(1), .gpu),
                ("Tg0X", .gpu(2), .gpu),
                ("Tg0d", .gpu(3), .gpu),
                ("Tg0g", .gpu(4), .gpu),
                ("Tg0j", .gpu(5), .gpu),
                ("Tg1Y", .gpu(6), .gpu),
                ("Tg1c", .gpu(7), .gpu),
                ("Tg1g", .gpu(8), .gpu),
            ]
        }

        labels = Dictionary(
            uniqueKeysWithValues: entries.map {
                ($0.key, Label(name: $0.name.localized, group: $0.group))
            })
        orderedKeys = entries.map(\.key).sorted()
    }

    subscript(key: String) -> Label? { labels[key] }

    private static func family(for chipBrand: String) -> Family? {
        let components = chipBrand.split(whereSeparator: \.isWhitespace)
        guard components.count == 2 || components.count == 3,
            components[0] == "Apple",
            components[1].first == "M",
            components[1].dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }),
            let generation = Int(components[1].dropFirst())
        else { return nil }

        let family: Family
        let supportedVariants: Set<String>
        switch generation {
        case 1:
            family = .m1
            supportedVariants = ["Pro", "Max", "Ultra"]
        case 2:
            family = .m2
            supportedVariants = ["Pro", "Max", "Ultra"]
        case 3:
            family = .m3
            supportedVariants = ["Pro", "Max", "Ultra"]
        case 4:
            family = .m4
            supportedVariants = ["Pro", "Max"]
        case 5:
            family = .m5
            supportedVariants = ["Pro", "Max", "Ultra"]
        default:
            return nil
        }

        if components.count == 3, !supportedVariants.contains(String(components[2])) {
            return nil
        }
        return family
    }
}
