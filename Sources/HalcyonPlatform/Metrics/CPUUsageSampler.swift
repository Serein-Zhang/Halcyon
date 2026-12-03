import Darwin

/// Whole-machine and per-logical-CPU busy fractions from Mach tick deltas.
struct CPUUsageSampler {
    private var previous: [UInt32]?
    private var current: [UInt32]?

    /// Reuse the task's host port across samples instead of reacquiring it for every read.
    private static let hostPort = mach_host_self()

    /// Both values are nil on the first call or when ticks are unreadable.
    mutating func sample(includeCores: Bool = true) -> (total: Double?, cores: [Double]?) {
        guard Self.ticks(into: &current) else {
            previous = nil
            return (nil, nil)
        }
        let usage: (total: Double?, cores: [Double]?)
        if let previous, let current {
            usage = Self.calculateBusyFractions(
                previous: previous, current: current, includeCores: includeCores)
        } else {
            usage = (nil, nil)
        }
        swap(&previous, &current)
        return usage
    }

    mutating func reset() {
        previous = nil
    }

    /// Per-CPU `CPU_STATE_MAX` tick counters (user, system, idle, nice), flattened in CPU order.
    /// Reuses alternating buffers so each sample avoids allocating a new tick array.
    private static func ticks(into output: inout [UInt32]?) -> Bool {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard
            host_processor_info(
                hostPort, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
                == KERN_SUCCESS,
            let info
        else { return false }
        defer {
            vm_deallocate(
                mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let count = Int(cpuCount) * Int(CPU_STATE_MAX)
        guard count > 0, count <= Int(infoCount) else { return false }
        if output == nil { output = [] }
        output!.removeAll(keepingCapacity: true)
        output!.reserveCapacity(count)
        for tick in UnsafeBufferPointer(start: info, count: count) {
            output!.append(UInt32(bitPattern: tick))
        }
        return true
    }

    /// Counters are 32-bit and each individual CPU state can wrap.
    static func busyFractions(
        previous: [UInt32],
        current: [UInt32]
    ) -> (total: Double?, cores: [Double]?) {
        calculateBusyFractions(previous: previous, current: current, includeCores: true)
    }

    private static func calculateBusyFractions(
        previous: [UInt32],
        current: [UInt32],
        includeCores: Bool
    ) -> (total: Double?, cores: [Double]?) {
        let states = Int(CPU_STATE_MAX)
        guard previous.count == current.count, !current.isEmpty, current.count % states == 0
        else { return (nil, nil) }
        var allBusy: UInt64 = 0
        var allTotal: UInt64 = 0
        var cores: [Double]? = includeCores ? [] : nil
        if includeCores {
            cores?.reserveCapacity(current.count / states)
        }
        for start in stride(from: 0, to: current.count, by: states) {
            var busy: UInt64 = 0
            var total: UInt64 = 0
            for state in 0..<states {
                let delta = UInt64(current[start + state] &- previous[start + state])
                total += delta
                if state != Int(CPU_STATE_IDLE) { busy += delta }
            }
            allBusy += busy
            allTotal += total
            if includeCores {
                if total == 0 {
                    cores = nil
                } else {
                    cores?.append(Double(busy) / Double(total))
                }
            }
        }
        let fraction = allTotal > 0 ? Double(allBusy) / Double(allTotal) : nil
        return (fraction, cores)
    }

    static func busyFraction(previous: [UInt32], current: [UInt32]) -> Double? {
        calculateBusyFractions(previous: previous, current: current, includeCores: false).total
    }
}
