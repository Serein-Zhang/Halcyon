import Darwin
import Dispatch
import HalcyonPlatform

// Standalone, optimized build; see docs/development/SAMPLING-PERFORMANCE.md. Never starts the app or helper.
@main enum SamplingBenchmark {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3, let iterations = Int(arguments[2]), iterations > 0 else {
            print("Usage: benchmark-sampling {core|smc|hid|system|full} ITERATIONS")
            exit(EX_USAGE)
        }
        let groups: SamplingGroups
        switch arguments[1] {
        case "core": groups = []
        case "smc": groups = [.fans, .smcPower]
        case "hid": groups = [.auxiliarySensors]
        case "system": groups = [.systemMetrics]
        case "full": groups = .all
        default: exit(EX_USAGE)
        }

        let monitor = HardwareMonitor()
        for _ in 0..<10 { _ = monitor.snapshot(groups: groups) }
        var primaryReads = 0
        var fanRPMReads = 0
        var fanRangeReads = 0
        var targetRPMReads = 0
        var systemWattsReads = 0
        var adapterWattsReads = 0
        var sensorReads = 0
        var before = rusage()
        var after = rusage()
        guard getrusage(RUSAGE_SELF, &before) == 0 else { exit(EX_OSERR) }
        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<iterations {
            let result = monitor.snapshot(groups: groups)
            if result.temperature != nil { primaryReads += 1 }
            if case .available(let fans) = result.fans {
                for fan in fans {
                    if fan.rpm != nil { fanRPMReads += 1 }
                    if fan.minimumRPM != nil && fan.maximumRPM != nil { fanRangeReads += 1 }
                    if fan.targetRPM != nil { targetRPMReads += 1 }
                }
            }
            if result.power.systemWatts != nil { systemWattsReads += 1 }
            if result.power.adapterInputWatts != nil { adapterWattsReads += 1 }
            sensorReads += result.sensors.count
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        guard getrusage(RUSAGE_SELF, &after) == 0 else { exit(EX_OSERR) }
        let cpuMicros =
            microseconds(after.ru_utime) + microseconds(after.ru_stime)
            - microseconds(before.ru_utime) - microseconds(before.ru_stime)
        print(
            "mode,iterations,wall_us_per_sample,cpu_us_per_sample,peak_rss_bytes,primary,fan_rpm,fan_ranges,fan_targets,system_watts,adapter_watts,sensors"
        )
        print(
            "\(arguments[1]),\(iterations),\(Double(elapsed) / 1000 / Double(iterations)),\(cpuMicros / Double(iterations)),\(after.ru_maxrss),\(primaryReads),\(fanRPMReads),\(fanRangeReads),\(targetRPMReads),\(systemWattsReads),\(adapterWattsReads),\(sensorReads)"
        )
    }

    private static func microseconds(_ time: timeval) -> Double {
        Double(time.tv_sec) * 1_000_000 + Double(time.tv_usec)
    }
}
