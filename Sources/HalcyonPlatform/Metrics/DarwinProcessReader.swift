import Darwin

package struct ProcessIdentity: Hashable, Sendable {
    package let pid: Int32
    package let startSeconds: UInt64
    package let startMicroseconds: UInt64

    package init(pid: Int32, startSeconds: UInt64, startMicroseconds: UInt64) {
        self.pid = pid
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }
}

package struct ProcessMetadata: Equatable, Sendable {
    package let identity: ProcessIdentity
    package let name: String?
    package let ownerUID: UInt32
    package let effectiveUID: UInt32

    package init(identity: ProcessIdentity, name: String?, ownerUID: UInt32, effectiveUID: UInt32) {
        self.identity = identity
        self.name = name
        self.ownerUID = ownerUID
        self.effectiveUID = effectiveUID
    }
}

package enum ProcessReadingAvailability: Equatable, Sendable {
    case readable
    case permissionDenied
    case unavailable
}

package struct ProcessRawReading: Equatable, Sendable {
    package let pid: Int32
    package let identity: ProcessIdentity?
    package let name: String?
    package let ownerUID: UInt32?
    package let cpuNanoseconds: UInt64?
    package let memoryBytes: UInt64?
    package let availability: ProcessReadingAvailability

    package init(
        pid: Int32,
        identity: ProcessIdentity?,
        name: String?,
        ownerUID: UInt32?,
        cpuNanoseconds: UInt64?,
        memoryBytes: UInt64?,
        availability: ProcessReadingAvailability
    ) {
        self.pid = pid
        self.identity = identity
        self.name = name
        self.ownerUID = ownerUID
        self.cpuNanoseconds = cpuNanoseconds
        self.memoryBytes = memoryBytes
        self.availability = availability
    }
}

package enum DarwinProcessReader {
    private struct BSDRead {
        let info: proc_bsdinfo?
        let error: Int32
    }

    private struct ResourceUsageRead {
        let info: rusage_info_v4?
        let error: Int32
    }

    private static let maximumProcessCount = 131_072
    private static let enumerationAttempts = 3
    private static let enumerationSlackRecords = 16
    private static let cpuTimebase: (numerator: UInt64, denominator: UInt64)? = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.numer > 0, info.denom > 0 else {
            return nil
        }
        return (UInt64(info.numer), UInt64(info.denom))
    }()

    /// Reads all enumerated processes without filtering by UID. Individual access failures remain
    /// explicit in each row; `nil` means that the process list itself could not be read safely.
    static func readAll() -> [ProcessRawReading]? {
        guard let pids = processIDs() else { return nil }
        return pids.map(read)
    }

    /// Reads process identity and credentials from the public BSD process-information API.
    package static func metadata(for pid: Int32) -> ProcessMetadata? {
        guard pid > 0,
            let info = bsdInfo(for: pid).info,
            let identity = identity(from: info, expectedPID: pid)
        else { return nil }
        return metadata(from: info, identity: identity)
    }

    private static func read(_ pid: Int32) -> ProcessRawReading {
        let initial = bsdInfo(for: pid)
        guard let initialInfo = initial.info else {
            return ProcessRawReading(
                pid: pid, identity: nil, name: nil, ownerUID: nil,
                cpuNanoseconds: nil, memoryBytes: nil,
                availability: availability(for: initial.error))
        }

        guard let identity = Self.identity(from: initialInfo, expectedPID: pid) else {
            return ProcessRawReading(
                pid: pid, identity: nil, name: processName(from: initialInfo),
                ownerUID: UInt32(initialInfo.pbi_ruid), cpuNanoseconds: nil,
                memoryBytes: nil, availability: .unavailable)
        }
        let processMetadata = metadata(from: initialInfo, identity: identity)

        let usage = resourceUsage(for: pid)
        guard let usageInfo = usage.info else {
            let latest = bsdInfo(for: pid)
            let currentIdentity = latest.info.flatMap {
                Self.identity(from: $0, expectedPID: pid)
            }
            let availability: ProcessReadingAvailability
            if let currentIdentity {
                availability = currentIdentity == identity
                    ? Self.availability(for: usage.error) : .unavailable
            } else if Self.availability(for: usage.error) == .permissionDenied
                || Self.availability(for: latest.error) == .permissionDenied
            {
                availability = .permissionDenied
            } else {
                availability = .unavailable
            }
            return ProcessRawReading(
                pid: pid, identity: identity, name: processMetadata.name,
                ownerUID: processMetadata.ownerUID, cpuNanoseconds: nil, memoryBytes: nil,
                availability: availability)
        }

        // proc_pid_rusage can race process exit or PID reuse. Only publish its counters if the
        // same BSD start-time identity still owns the PID after the rusage read.
        let latest = bsdInfo(for: pid)
        guard let latestInfo = latest.info,
            Self.identity(from: latestInfo, expectedPID: pid) == identity
        else {
            return ProcessRawReading(
                pid: pid, identity: identity, name: processMetadata.name,
                ownerUID: processMetadata.ownerUID, cpuNanoseconds: nil, memoryBytes: nil,
                availability: .unavailable)
        }

        // Darwin's rusage CPU counters are Mach ticks, not nanoseconds on Apple Silicon.
        let (ticks, overflow) = usageInfo.ri_user_time.addingReportingOverflow(
            usageInfo.ri_system_time)
        let cpuNanoseconds: UInt64?
        if !overflow, let timebase = cpuTimebase {
            cpuNanoseconds = nanoseconds(
                fromMachTicks: ticks, numerator: timebase.numerator, denominator: timebase.denominator)
        } else {
            cpuNanoseconds = nil
        }

        return ProcessRawReading(
            pid: pid, identity: identity, name: processMetadata.name,
            ownerUID: processMetadata.ownerUID, cpuNanoseconds: cpuNanoseconds,
            memoryBytes: usageInfo.ri_phys_footprint, availability: .readable)
    }

    static func nanoseconds(fromMachTicks ticks: UInt64, numerator: UInt64, denominator: UInt64)
        -> UInt64?
    {
        guard numerator > 0, denominator > 0 else { return nil }
        if numerator == denominator { return ticks }
        let product = ticks.multipliedFullWidth(by: numerator)
        guard product.high < denominator else { return nil }
        return denominator.dividingFullWidth(product).quotient
    }

    private static func processIDs() -> [Int32]? {
        let recordSize = MemoryLayout<pid_t>.stride
        guard recordSize > 0,
            recordSize <= Int.max / maximumProcessCount
        else { return nil }
        let maximumBytes = recordSize * maximumProcessCount

        errno = 0
        let initialBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        // libproc returns zero on failure, and a live caller cannot enumerate an empty system.
        guard initialBytes > 0,
            let initialCapacity = enumerationCapacity(
                for: Int(initialBytes), recordSize: recordSize, maximumBytes: maximumBytes)
        else { return nil }
        var capacity = initialCapacity

        for _ in 0..<enumerationAttempts {
            let storage = UnsafeMutablePointer<pid_t>.allocate(capacity: capacity / recordSize)
            defer { storage.deallocate() }

            errno = 0
            let returnedBytes = proc_listpids(
                UInt32(PROC_ALL_PIDS), 0, storage, Int32(capacity))
            let error = errno

            if returnedBytes == 0 {
                guard error == ENOMEM else { return nil }
                errno = 0
                let newlyRequired = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
                guard newlyRequired > 0 else { return nil }
                let (minimumNextCapacity, overflow) = capacity.addingReportingOverflow(recordSize)
                guard !overflow,
                    let nextCapacity = enumerationCapacity(
                        for: max(Int(newlyRequired), minimumNextCapacity),
                        recordSize: recordSize, maximumBytes: maximumBytes),
                    nextCapacity > capacity
                else { return nil }
                capacity = nextCapacity
                continue
            }

            let actualBytes = Int(returnedBytes)
            guard actualBytes % recordSize == 0 else { return nil }
            if actualBytes < capacity {
                let processCount = actualBytes / recordSize
                var pids: [Int32] = []
                pids.reserveCapacity(processCount)
                for pid in UnsafeBufferPointer(start: storage, count: processCount) where pid > 0 {
                    pids.append(pid)
                }
                return pids
            }

            // A full buffer may be an exact fit or a truncated list. Grow before publishing it.
            errno = 0
            let newlyRequired = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
            guard newlyRequired > 0 else { return nil }
            let (minimumNextCapacity, overflow) = capacity.addingReportingOverflow(recordSize)
            guard !overflow,
                let nextCapacity = enumerationCapacity(
                    for: max(Int(newlyRequired), max(actualBytes, minimumNextCapacity)),
                    recordSize: recordSize, maximumBytes: maximumBytes),
                nextCapacity > capacity
            else { return nil }
            capacity = nextCapacity
        }
        return nil
    }

    private static func enumerationCapacity(
        for requiredBytes: Int, recordSize: Int, maximumBytes: Int
    ) -> Int? {
        guard requiredBytes >= 0, requiredBytes <= maximumBytes,
            recordSize > 0
        else { return nil }
        let minimumSlack = recordSize * enumerationSlackRecords
        let slack = max(minimumSlack, requiredBytes / 4)
        let (paddedBytes, paddingOverflow) = requiredBytes.addingReportingOverflow(slack)
        guard !paddingOverflow else { return nil }
        let remainder = paddedBytes % recordSize
        let roundUp = remainder == 0 ? 0 : recordSize - remainder
        let (roundedBytes, roundingOverflow) = paddedBytes.addingReportingOverflow(roundUp)
        guard !roundingOverflow else { return nil }
        return min(roundedBytes, maximumBytes)
    }


    private static func bsdInfo(for pid: Int32) -> BSDRead {
        guard pid > 0 else { return BSDRead(info: nil, error: 0) }
        var info = proc_bsdinfo()
        let expectedSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        errno = 0
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, expectedSize)
        let error = errno
        guard result == expectedSize, info.pbi_pid == UInt32(pid) else {
            return BSDRead(info: nil, error: error)
        }
        return BSDRead(info: info, error: 0)
    }

    private static func resourceUsage(for pid: Int32) -> ResourceUsageRead {
        var info = rusage_info_v4()
        var error: Int32 = 0
        let result = withUnsafeMutableBytes(of: &info) { buffer -> Int32 in
            guard let baseAddress = buffer.baseAddress else { return -1 }
            // proc_pid_rusage imports its opaque output buffer as rusage_info_t *.
            let output = baseAddress.assumingMemoryBound(to: rusage_info_t?.self)
            errno = 0
            let status = proc_pid_rusage(pid, RUSAGE_INFO_V4, output)
            error = errno
            return status
        }
        return ResourceUsageRead(info: result == 0 ? info : nil, error: error)
    }

    private static func identity(from info: proc_bsdinfo, expectedPID: Int32) -> ProcessIdentity? {
        guard expectedPID > 0, info.pbi_pid == UInt32(expectedPID),
            info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000
        else { return nil }
        return ProcessIdentity(
            pid: expectedPID, startSeconds: info.pbi_start_tvsec,
            startMicroseconds: info.pbi_start_tvusec)
    }

    private static func metadata(
        from info: proc_bsdinfo, identity: ProcessIdentity
    ) -> ProcessMetadata {
        ProcessMetadata(
            identity: identity, name: processName(from: info),
            ownerUID: UInt32(info.pbi_ruid), effectiveUID: UInt32(info.pbi_uid))
    }

    private static func processName(from info: proc_bsdinfo) -> String? {
        fixedString(info.pbi_name) ?? fixedString(info.pbi_comm)
    }

    private static func fixedString<Buffer>(_ buffer: Buffer) -> String? {
        withUnsafeBytes(of: buffer) { bytes in
            let end = bytes.firstIndex(of: 0) ?? bytes.endIndex
            guard end > bytes.startIndex else { return nil }
            return String(decoding: bytes[..<end], as: UTF8.self)
        }
    }

    private static func availability(for error: Int32) -> ProcessReadingAvailability {
        error == EPERM || error == EACCES ? .permissionDenied : .unavailable
    }
}
