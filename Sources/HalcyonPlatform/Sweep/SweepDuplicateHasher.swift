import CryptoKit
import Darwin
import Dispatch
import Foundation

package enum SweepDuplicateHasher {
    package static func duplicateSets(
        among files: [SweepDuplicateFile], options: SweepDuplicateOptions,
        progress: @Sendable (SweepDuplicateStage, Int64, Int64) -> Void,
        isCancelled: @Sendable () -> Bool
    ) -> SweepDuplicateHashing? {
        // 进度回调只在本次调用期间由 ProgressReporter 持有，调用返回前全部读取已结束。
        withoutActuallyEscaping(progress) { progress in
            hashedSets(among: files, options: options, progress: progress, isCancelled: isCancelled)
        }
    }

    private static func hashedSets(
        among files: [SweepDuplicateFile], options: SweepDuplicateOptions,
        progress: @escaping @Sendable (SweepDuplicateStage, Int64, Int64) -> Void,
        isCancelled: @Sendable () -> Bool
    ) -> SweepDuplicateHashing? {
        guard !isCancelled() else { return nil }

        var filesBySize: [Int64: [SweepDuplicateFile]] = [:]
        for file in files where file.size > 0 {
            filesBySize[file.size, default: []].append(file)
        }

        let sampleSize = Int64(options.sampleSize)
        var sampleJobs: [SampleJob] = []
        for size in filesBySize.keys.sorted() {
            guard let bucket = filesBySize[size] else { continue }
            var ordered = bucket.sorted(by: pathOrder)
            var seenInodes = Set<InodeIdentity>()
            ordered.removeAll { file in
                !seenInodes.insert(InodeIdentity(device: file.device, inode: file.inode)).inserted
            }
            guard ordered.count > 1 else { continue }

            let usesWholeFile = size <= sampleSize || size - sampleSize <= sampleSize
            let bytesToRead = usesWholeFile ? size : sampleSize * 2
            sampleJobs.append(contentsOf: ordered.map {
                SampleJob(file: $0, bytesToRead: bytesToRead, usesWholeFile: usesWholeFile)
            })
        }

        guard !isCancelled() else { return nil }
        var unreadableCount = 0
        var permissionDeniedCount = 0
        var fullDigestRecords: [DigestRecord] = []
        var sampledRecords: [DigestRecord] = []

        if !sampleJobs.isEmpty {
            let totalBytes = sampleJobs.reduce(Int64(0)) { saturatingAdd($0, $1.bytesToRead) }
            let reporter = ProgressReporter(stage: .sampling, totalBytes: totalBytes, callback: progress)
            reporter.begin()
            let outcomes = parallelMap(
                sampleJobs, maximumConcurrentReads: options.maximumConcurrentReads,
                readBufferSize: options.readBufferSize, isCancelled: isCancelled
            ) { job, buffer in
                sample(job, sampleSize: sampleSize, buffer: buffer, reporter: reporter, isCancelled: isCancelled)
            }
            guard !isCancelled(), outcomes.count == sampleJobs.count else { return nil }

            for index in sampleJobs.indices {
                guard let outcome = outcomes[index] else { return nil }
                switch outcome {
                case let .full(file, digest):
                    fullDigestRecords.append(DigestRecord(file: file, digest: digest))
                case let .sampled(file, digest):
                    sampledRecords.append(DigestRecord(file: file, digest: digest))
                case let .unreadable(permissionDenied):
                    unreadableCount += 1
                    if permissionDenied { permissionDeniedCount += 1 }
                case .cancelled:
                    return nil
                }
            }
        }

        var filesBySample: [DigestKey: [SweepDuplicateFile]] = [:]
        for record in sampledRecords {
            filesBySample[DigestKey(size: record.file.size, digest: record.digest), default: []].append(record.file)
        }

        var fullHashJobs: [SweepDuplicateFile] = []
        for bucket in filesBySample.values where bucket.count > 1 {
            fullHashJobs.append(contentsOf: bucket)
        }
        fullHashJobs.sort(by: pathOrder)

        if !fullHashJobs.isEmpty {
            let totalBytes = fullHashJobs.reduce(Int64(0)) { saturatingAdd($0, $1.size) }
            let reporter = ProgressReporter(stage: .hashing, totalBytes: totalBytes, callback: progress)
            reporter.begin()
            let outcomes = parallelMap(
                fullHashJobs, maximumConcurrentReads: options.maximumConcurrentReads,
                readBufferSize: options.readBufferSize, isCancelled: isCancelled
            ) { file, buffer in
                hash(file, buffer: buffer, reporter: reporter, isCancelled: isCancelled)
            }
            guard !isCancelled(), outcomes.count == fullHashJobs.count else { return nil }

            for index in fullHashJobs.indices {
                guard let outcome = outcomes[index] else { return nil }
                switch outcome {
                case let .hashed(file, digest):
                    fullDigestRecords.append(DigestRecord(file: file, digest: digest))
                case let .unreadable(permissionDenied):
                    unreadableCount += 1
                    if permissionDenied { permissionDeniedCount += 1 }
                case .cancelled:
                    return nil
                }
            }
        }

        guard !isCancelled() else { return nil }
        var filesByDigest: [DigestKey: [SweepDuplicateFile]] = [:]
        for record in fullDigestRecords {
            filesByDigest[DigestKey(size: record.file.size, digest: record.digest), default: []].append(record.file)
        }

        let keys = filesByDigest.keys.sorted {
            if $0.digest != $1.digest { return $0.digest < $1.digest }
            return $0.size < $1.size
        }
        var sets: [SweepDuplicateHashedSet] = []
        sets.reserveCapacity(filesByDigest.count)
        for key in keys {
            guard let bucket = filesByDigest[key] else { continue }
            var seenInodes = Set<InodeIdentity>()
            let ordered = bucket.sorted(by: pathOrder).filter { file in
                seenInodes.insert(InodeIdentity(device: file.device, inode: file.inode)).inserted
            }
            guard ordered.count > 1 else { continue }
            sets.append(SweepDuplicateHashedSet(digest: key.digest, files: ordered))
        }

        return SweepDuplicateHashing(
            sets: sets, unreadableCount: unreadableCount,
            permissionDeniedCount: permissionDeniedCount)
    }

    private static func sample(
        _ job: SampleJob, sampleSize: Int64, buffer: ReadBuffer, reporter: ProgressReporter,
        isCancelled: @Sendable () -> Bool
    ) -> SampleOutcome {
        guard !isCancelled() else { return .cancelled }
        guard let previousPolicy = disableDatalessMaterialization() else {
            reporter.finishFile()
            return .unreadable(permissionDenied: false)
        }
        defer { restoreDatalessMaterialization(previousPolicy) }
        errno = 0
        let descriptor = openForReading(job.file.url)
        let openError = errno
        guard descriptor >= 0 else {
            reporter.finishFile()
            return .unreadable(permissionDenied: isPermissionDenied(openError))
        }
        defer { Darwin.close(descriptor) }
        _ = Darwin.fcntl(descriptor, F_NOCACHE, 1)
        guard let initial = snapshot(descriptor), initial.matches(job.file) else {
            reporter.finishFile()
            return .unreadable(permissionDenied: false)
        }

        var hasher = SHA256()
        let result: ReadResult
        if job.usesWholeFile {
            result = readRange(
                descriptor, file: job.file, version: initial, offset: 0, length: job.file.size,
                buffer: buffer, hasher: &hasher, reporter: reporter, isCancelled: isCancelled
            )
        } else {
            let first = readRange(
                descriptor, file: job.file, version: initial, offset: 0, length: sampleSize,
                buffer: buffer, hasher: &hasher, reporter: reporter, isCancelled: isCancelled
            )
            guard first == .complete else {
                if first != .cancelled { reporter.finishFile() }
                return first == .cancelled
                    ? .cancelled : .unreadable(permissionDenied: first == .permissionDenied)
            }
            result = readRange(
                descriptor, file: job.file, version: initial, offset: job.file.size - sampleSize,
                length: sampleSize, buffer: buffer, hasher: &hasher, reporter: reporter,
                isCancelled: isCancelled
            )
        }

        guard result == .complete else {
            if result != .cancelled { reporter.finishFile() }
            return result == .cancelled
                ? .cancelled : .unreadable(permissionDenied: result == .permissionDenied)
        }
        reporter.finishFile()
        let digest = hexString(hasher.finalize())
        return job.usesWholeFile ? .full(job.file, digest) : .sampled(job.file, digest)
    }

    private static func hash(
        _ file: SweepDuplicateFile, buffer: ReadBuffer, reporter: ProgressReporter,
        isCancelled: @Sendable () -> Bool
    ) -> HashOutcome {
        guard !isCancelled() else { return .cancelled }
        guard let previousPolicy = disableDatalessMaterialization() else {
            reporter.finishFile()
            return .unreadable(permissionDenied: false)
        }
        defer { restoreDatalessMaterialization(previousPolicy) }
        errno = 0
        let descriptor = openForReading(file.url)
        let openError = errno
        guard descriptor >= 0 else {
            reporter.finishFile()
            return .unreadable(permissionDenied: isPermissionDenied(openError))
        }
        defer { Darwin.close(descriptor) }
        _ = Darwin.fcntl(descriptor, F_NOCACHE, 1)
        guard let initial = snapshot(descriptor), initial.matches(file) else {
            reporter.finishFile()
            return .unreadable(permissionDenied: false)
        }

        var hasher = SHA256()
        let result = readRange(
            descriptor, file: file, version: initial, offset: 0, length: file.size,
            buffer: buffer, hasher: &hasher, reporter: reporter, isCancelled: isCancelled
        )
        guard result == .complete else {
            if result != .cancelled { reporter.finishFile() }
            return result == .cancelled
                ? .cancelled : .unreadable(permissionDenied: result == .permissionDenied)
        }
        reporter.finishFile()
        return .hashed(file, hexString(hasher.finalize()))
    }

    private static func readRange(
        _ descriptor: Int32, file: SweepDuplicateFile, version: FileSnapshot,
        offset: Int64, length: Int64, buffer: ReadBuffer, hasher: inout SHA256,
        reporter: ProgressReporter, isCancelled: @Sendable () -> Bool
    ) -> ReadResult {
        var completed: Int64 = 0
        guard let baseAddress = buffer.raw.baseAddress else { return .unreadable }

        while completed < length {
            guard !isCancelled() else { return .cancelled }
            guard let before = snapshot(descriptor), before == version, before.matches(file) else {
                return .unreadable
            }

            let remaining = length - completed
            let amount = Int(min(remaining, Int64(buffer.raw.count)))
            let bytesRead = Darwin.pread(descriptor, baseAddress, amount, off_t(offset + completed))
            let readError = bytesRead < 0 ? errno : 0
            if bytesRead > 0 { reporter.didRead(Int64(bytesRead)) }
            if bytesRead < 0 {
                if readError == EINTR { continue }
                return isPermissionDenied(readError) ? .permissionDenied : .unreadable
            }

            guard let after = snapshot(descriptor), after == version, after.matches(file) else {
                return .unreadable
            }
            guard bytesRead > 0 else { return .unreadable }

            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: baseAddress, count: Int(bytesRead)))
            completed += Int64(bytesRead)
        }
        return .complete
    }

    private static func isPermissionDenied(_ errorCode: Int32) -> Bool {
        errorCode == EACCES || errorCode == EPERM
    }

    private static func parallelMap<Job: Sendable, Output: Sendable>(
        _ jobs: [Job], maximumConcurrentReads: Int, readBufferSize: Int,
        isCancelled: @Sendable () -> Bool,
        operation: @Sendable (Job, ReadBuffer) -> Output
    ) -> [Int: Output] {
        guard !jobs.isEmpty else { return [:] }
        let workerCount = min(maximumConcurrentReads, jobs.count)
        let state = WorkState<Output>()
        DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
            var bytes = [UInt8](repeating: 0, count: readBufferSize)
            bytes.withUnsafeMutableBytes { rawBuffer in
                let buffer = ReadBuffer(raw: rawBuffer)
                while !isCancelled() {
                    guard let index = state.claimNext(limit: jobs.count) else { break }
                    state.store(operation(jobs[index], buffer), at: index)
                }
            }
        }
        return state.results()
    }

    private static func snapshot(_ descriptor: Int32) -> FileSnapshot? {
        var info = stat()
        guard Darwin.fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return FileSnapshot(info)
    }

    private static func disableDatalessMaterialization() -> Int32? {
        let previousPolicy = Darwin.getiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard previousPolicy >= 0,
              Darwin.setiopolicy_np(
                IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            return nil
        }
        return previousPolicy
    }

    private static func restoreDatalessMaterialization(_ policy: Int32) {
        _ = Darwin.setiopolicy_np(
            IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, policy)
    }

    private static func openForReading(_ url: URL) -> Int32 {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
    }

    private static func pathOrder(_ lhs: SweepDuplicateFile, _ rhs: SweepDuplicateFile) -> Bool {
        if lhs.url.path != rhs.url.path { return lhs.url.path < rhs.url.path }
        if lhs.device != rhs.device { return lhs.device < rhs.device }
        return lhs.inode < rhs.inode
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
    }

    private static func hexString(_ digest: SHA256.Digest) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(SHA256.byteCount * 2)
        for byte in digest {
            bytes.append(digits[Int(byte >> 4)])
            bytes.append(digits[Int(byte & 0x0f)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

private struct InodeIdentity: Hashable {
    let device: Int64
    let inode: Int64
}

private struct DigestKey: Hashable {
    let size: Int64
    let digest: String
}

private struct DigestRecord {
    let file: SweepDuplicateFile
    let digest: String
}

private struct SampleJob: Sendable {
    let file: SweepDuplicateFile
    let bytesToRead: Int64
    let usesWholeFile: Bool
}

private enum SampleOutcome: Sendable {
    case full(SweepDuplicateFile, String)
    case sampled(SweepDuplicateFile, String)
    case unreadable(permissionDenied: Bool)
    case cancelled
}

private enum HashOutcome: Sendable {
    case hashed(SweepDuplicateFile, String)
    case unreadable(permissionDenied: Bool)
    case cancelled
}

private enum ReadResult: Equatable {
    case complete
    case unreadable
    case permissionDenied
    case cancelled
}

private struct FileSnapshot: Equatable {
    let size: Int64
    let device: Int64
    let inode: Int64
    let modifiedSeconds: Int64
    let modifiedNanoseconds: Int64
    let changedSeconds: Int64
    let changedNanoseconds: Int64

    init(_ info: stat) {
        size = Int64(info.st_size)
        device = Int64(info.st_dev)
        inode = Int64(info.st_ino)
        modifiedSeconds = Int64(info.st_mtimespec.tv_sec)
        modifiedNanoseconds = Int64(info.st_mtimespec.tv_nsec)
        changedSeconds = Int64(info.st_ctimespec.tv_sec)
        changedNanoseconds = Int64(info.st_ctimespec.tv_nsec)
    }

    func matches(_ file: SweepDuplicateFile) -> Bool {
        size == file.size && device == file.device && inode == file.inode
    }
}

private struct ReadBuffer: @unchecked Sendable {
    let raw: UnsafeMutableRawBufferPointer
}

private final class WorkState<Output: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var nextIndex = 0
    private var stored: [Int: Output] = [:]

    func claimNext(limit: Int) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard nextIndex < limit else { return nil }
        defer { nextIndex += 1 }
        return nextIndex
    }

    func store(_ output: Output, at index: Int) {
        lock.lock()
        stored[index] = output
        lock.unlock()
    }

    func results() -> [Int: Output] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private final class ProgressReporter: @unchecked Sendable {
    private static let reportInterval: Int64 = 8 * 1_024 * 1_024

    private let stage: SweepDuplicateStage
    private let totalBytes: Int64
    private let callback: @Sendable (SweepDuplicateStage, Int64, Int64) -> Void
    private let lock = NSLock()
    private var bytesRead: Int64 = 0
    private var lastReportedBytes: Int64 = 0

    init(
        stage: SweepDuplicateStage, totalBytes: Int64,
        callback: @escaping @Sendable (SweepDuplicateStage, Int64, Int64) -> Void
    ) {
        self.stage = stage
        self.totalBytes = totalBytes
        self.callback = callback
    }

    func begin() {
        lock.lock()
        callback(stage, bytesRead, totalBytes)
        lock.unlock()
    }

    func didRead(_ count: Int64) {
        lock.lock()
        bytesRead = min(totalBytes, Self.saturatingAdd(bytesRead, count))
        if bytesRead - lastReportedBytes >= Self.reportInterval {
            lastReportedBytes = bytesRead
            callback(stage, bytesRead, totalBytes)
        }
        lock.unlock()
    }

    func finishFile() {
        lock.lock()
        lastReportedBytes = bytesRead
        callback(stage, bytesRead, totalBytes)
        lock.unlock()
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? .max : sum
    }
}
