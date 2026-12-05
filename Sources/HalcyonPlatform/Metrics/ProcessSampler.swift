import Dispatch

package struct ProcessSample: Identifiable, Equatable, Sendable {
    package let pid: Int32
    package let identity: ProcessIdentity?
    package let name: String?
    package let ownerUID: UInt32?
    package let cpuPercent: Double?
    package let memoryBytes: UInt64?
    package let availability: ProcessReadingAvailability

    package var id: Int32 { pid }

    package init(
        pid: Int32,
        identity: ProcessIdentity?,
        name: String?,
        ownerUID: UInt32?,
        cpuPercent: Double?,
        memoryBytes: UInt64?,
        availability: ProcessReadingAvailability
    ) {
        self.pid = pid
        self.identity = identity
        self.name = name
        self.ownerUID = ownerUID
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.availability = availability
    }
}

/// Projects cumulative process CPU time into single-core percentages.
struct ProcessCPUDelta {
    private struct Baseline {
        let identity: ProcessIdentity
        let cpuNanoseconds: UInt64
        let uptimeNanoseconds: UInt64
    }

    private var baselines: [Int32: Baseline] = [:]

    mutating func project(
        _ readings: [ProcessRawReading], at uptimeNanoseconds: UInt64
    ) -> [ProcessSample] {
        var nextBaselines: [Int32: Baseline] = [:]
        nextBaselines.reserveCapacity(readings.count)

        var samples: [ProcessSample] = []
        samples.reserveCapacity(readings.count)

        for reading in readings {
            var cpuPercent: Double?
            if reading.availability == .readable,
                let identity = reading.identity,
                let cpuNanoseconds = reading.cpuNanoseconds
            {
                if let previous = baselines[reading.pid],
                    previous.identity == identity,
                    uptimeNanoseconds > previous.uptimeNanoseconds,
                    cpuNanoseconds >= previous.cpuNanoseconds
                {
                    let cpuDelta = cpuNanoseconds - previous.cpuNanoseconds
                    let elapsed = uptimeNanoseconds - previous.uptimeNanoseconds
                    cpuPercent = Double(cpuDelta) / Double(elapsed) * 100
                }
                nextBaselines[reading.pid] = Baseline(
                    identity: identity,
                    cpuNanoseconds: cpuNanoseconds,
                    uptimeNanoseconds: uptimeNanoseconds
                )
            }

            samples.append(
                ProcessSample(
                    pid: reading.pid,
                    identity: reading.identity,
                    name: reading.name,
                    ownerUID: reading.ownerUID,
                    cpuPercent: cpuPercent,
                    memoryBytes: reading.memoryBytes,
                    availability: reading.availability
                ))
        }

        baselines = nextBaselines
        return samples
    }

    mutating func reset() {
        baselines.removeAll(keepingCapacity: true)
    }
}

package actor ProcessSampler {
    private var cpuDelta = ProcessCPUDelta()

    package init() {}

    package func sample() -> [ProcessSample]? {
        guard !Task.isCancelled else { return nil }
        guard let readings = DarwinProcessReader.readAll() else {
            cpuDelta.reset()
            return nil
        }
        guard !Task.isCancelled else {
            cpuDelta.reset()
            return nil
        }

        let samples = cpuDelta.project(
            readings, at: DispatchTime.now().uptimeNanoseconds)
        guard !Task.isCancelled else {
            cpuDelta.reset()
            return nil
        }
        return samples
    }
}
