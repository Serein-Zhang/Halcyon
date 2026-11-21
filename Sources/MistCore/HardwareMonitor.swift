internal import CSMC
import Darwin
import Foundation

package final class HardwareMonitor {
    let model = HardwareMonitor.modelIdentifier()
    private var connection: SMCConnection?
    #if arch(arm64)
        private let temperatureReader = HIDTemperatureOpen()

        deinit {
            if let temperatureReader { HIDTemperatureClose(temperatureReader) }
        }
    #endif

    package init() {}

    package func snapshot() -> HardwareSnapshot {
        let pressure = ThermalPressure(ProcessInfo.processInfo.thermalState)
        let fans = fanReadings()
        return HardwareSnapshot(
            model: model, pressure: pressure, temperature: temperature(), fans: fans)
    }

    private func fanReadings() -> FanReadings {
        // Apple identifies these chassis as Apple silicon MacBook Air (M1 through M5).
        // https://support.apple.com/en-us/102869
        switch model {
        case "MacBookAir10,1", "Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13",
            "Mac16,12", "Mac16,13", "Mac17,3", "Mac17,4":
            return .fanless
        default:
            break
        }
        do {
            if connection == nil { connection = try SMCConnection() }
            guard let connection else { return .unavailable }
            return try fans(from: connection)
        } catch SMCError.missingKey {
            return .unavailable
        } catch SMCError.serviceUnavailable {
            return .unsupported
        } catch {
            connection = nil
            return .unavailable
        }
    }

    static func modelIdentifier() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, (2...256).contains(size) else {
            return "未知机型"
        }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0,
            (2...bytes.count).contains(size), bytes[size - 1] == 0
        else { return "未知机型" }
        return String(decoding: bytes.prefix(size - 1), as: UTF8.self)
    }

    func temperature() -> TemperatureReading? {
        #if arch(arm64)
            var celsius = 0.0
            guard let temperatureReader, HIDTemperatureRead(temperatureReader, &celsius) else {
                return nil
            }
            return TemperatureReading(label: "PMU tdie 最高读数", celsius: celsius)
        #else
            // A proximity sensor is not a CPU junction or whole-system temperature.
            guard let value = try? connection?.read("TC0P"), let celsius = value.temperature else {
                return nil
            }
            return TemperatureReading(label: "CPU 邻近温度", celsius: celsius)
        #endif
    }

    private func fans(from smc: SMCConnection) throws -> FanReadings {
        let value = try smc.read("FNum")
        guard value.type == "ui8 ", value.bytes.count == 1, value.bytes[0] <= 10 else {
            return .unavailable
        }
        let count = Int(value.bytes[0])
        guard count > 0 else { return .fanless }
        return .available(
            (0..<count).map { index in
                FanReading(
                    id: index,
                    rpm: (try? smc.read("F\(index)Ac"))?.rpm,
                    minimumRPM: (try? smc.read("F\(index)Mn"))?.rpm,
                    maximumRPM: (try? smc.read("F\(index)Mx"))?.rpm
                )
            })
    }
}

extension SMCValue {
    private var littleEndianFloat: Double? {
        guard type == "flt ", bytes.count == 4 else { return nil }
        let bits =
            UInt32(bytes[0]) | (UInt32(bytes[1]) << 8) | (UInt32(bytes[2]) << 16)
            | (UInt32(bytes[3]) << 24)
        return Double(Float(bitPattern: bits))
    }

    var rpm: Double? {
        let number: Double?
        if type == "fpe2", bytes.count == 2 {
            number = Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1])) / 4
        } else {
            number = littleEndianFloat
        }
        guard let number, (0...20_000).contains(number) else { return nil }
        return number
    }

    var temperature: Double? {
        let number: Double?
        if type == "sp78", bytes.count == 2 {
            number = Double(Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))) / 256
        } else {
            number = littleEndianFloat
        }
        guard let number, (-20...125).contains(number) else { return nil }
        return number
    }
}
