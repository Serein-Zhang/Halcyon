import Foundation

struct SweepIndexShard: Sendable {
    let usage: SweepUsage
    let items: Int
    let directories: [String]
}

/// Version byte, row count, then rows in ascending String key order. Each row contains
/// the shared UTF-8 prefix length with the preceding key, the length-prefixed suffix,
/// allocated bytes, logical bytes, item count, and a counted list of length-prefixed names.
/// Integers use minimal unsigned base-128 encoding and may not exceed Int64.max.
/// This codec validates syntax, not whether the rows describe a complete directory tree.
enum SweepShardTable {
    private static let version: UInt8 = 1
    private static let maxPayloadBytes = 16 * 1_024 * 1_024
    private static let maxRows = 65_536
    private static let maxDirectoryReferences = maxRows
    private static let maxPathBytes = 4_096
    private static let maxComponentBytes = 1_023
    private static let maxDepth = 96 // Matches the live walker.
    // A tiny suffix must not let each row allocate another copy of a huge prefix.
    private static let maxRestoredPathBytes = 64 * 1_024 * 1_024

    static func encode(_ entries: [String: SweepIndexShard]) -> Data? {
        guard entries.count <= maxRows else { return nil }
        var data = Data([version])
        append(Int64(entries.count), to: &data)
        var previous = ""
        var pathBudget = maxRestoredPathBytes
        var referenceBudget = maxDirectoryReferences

        for (key, shard) in entries.sorted(by: { $0.key < $1.key }) {
            let directoryCount = shard.directories.count
            guard shard.usage.allocated >= 0, shard.usage.logical >= 0, shard.items >= 0,
                  directoryCount <= referenceBudget else { return nil }
            referenceBudget -= directoryCount

            var path = key
            let appended = path.withUTF8 { bytes in
                guard bytes.count <= pathBudget, isPath(bytes) else { return false }
                pathBudget -= bytes.count
                let prefix = previous.withUTF8 { base in
                    var count = 0
                    let limit = min(base.count, bytes.count)
                    while count < limit, base[count] == bytes[count] { count += 1 }
                    return count
                }
                append(Int64(prefix), to: &data)
                return appendBytes(UnsafeBufferPointer(rebasing: bytes[prefix...]), to: &data)
            }
            guard appended else { return nil }
            previous = path

            append(shard.usage.allocated, to: &data)
            append(shard.usage.logical, to: &data)
            append(Int64(shard.items), to: &data)
            append(Int64(directoryCount), to: &data)
            guard data.count <= maxPayloadBytes else { return nil }

            var seen: Set<String> = []
            if directoryCount > 1 { seen.reserveCapacity(directoryCount) }
            for var name in shard.directories {
                guard directoryCount == 1 || seen.insert(name).inserted else { return nil }
                let valid = name.withUTF8 { bytes in
                    isName(bytes) && appendBytes(bytes, to: &data)
                }
                guard valid else { return nil }
            }
        }
        return data
    }

    static func decode(_ data: Data) -> [String: SweepIndexShard]? {
        guard data.count <= maxPayloadBytes else { return nil }
        return data.withUnsafeBytes { raw in
            var reader = Reader(bytes: raw.bindMemory(to: UInt8.self))
            guard reader.readBytes(1)?.first == version,
                  let count = reader.readCount(upTo: maxRows),
                  count <= reader.remaining / 6 else { return nil }

            var entries: [String: SweepIndexShard] = [:]
            entries.reserveCapacity(count)
            var previous: String?
            var path: [UInt8] = []
            var pathBudget = maxRestoredPathBytes
            var referenceBudget = maxDirectoryReferences

            for _ in 0..<count {
                guard let prefix = reader.readCount(upTo: path.count),
                      let length = reader.readCount(upTo: maxPathBytes - prefix),
                      prefix + length <= pathBudget,
                      let suffix = reader.readBytes(length) else { return nil }
                pathBudget -= prefix + length
                path.removeLast(path.count - prefix)
                path.append(contentsOf: suffix)
                guard path.withUnsafeBufferPointer({ isPath($0) }),
                      let key = String(bytes: path, encoding: .utf8) else { return nil }
                if let previous, !(previous < key) { return nil }
                previous = key

                guard let allocated = reader.readInteger(), let logical = reader.readInteger(),
                      let items = reader.readCount(upTo: .max),
                      let directoryCount = reader.readCount(upTo: referenceBudget),
                      directoryCount <= reader.remaining / 2 else { return nil }
                referenceBudget -= directoryCount
                var directories: [String] = []
                directories.reserveCapacity(directoryCount)
                var seen: Set<String> = []
                if directoryCount > 1 { seen.reserveCapacity(directoryCount) }
                for _ in 0..<directoryCount {
                    guard let length = reader.readCount(upTo: maxComponentBytes),
                          let bytes = reader.readBytes(length), isName(bytes),
                          let name = String(bytes: bytes, encoding: .utf8),
                          directoryCount == 1 || seen.insert(name).inserted else { return nil }
                    directories.append(name)
                }
                let shard = SweepIndexShard(
                    usage: SweepUsage(allocated: allocated, logical: logical), items: items, directories: directories)
                guard entries.updateValue(shard, forKey: key) == nil else { return nil }
            }
            return reader.remaining == 0 ? entries : nil
        }
    }

    private static func isPath(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        guard bytes.count <= maxPathBytes else { return false }
        if bytes.isEmpty { return true } // The scan root.
        var start = 0
        var depth = 1
        for (index, byte) in bytes.enumerated() {
            if byte == 0 { return false }
            if byte == 47 {
                guard depth < maxDepth, isComponent(bytes, start..<index) else { return false }
                start = index + 1
                depth += 1
            }
        }
        return isComponent(bytes, start..<bytes.count)
    }

    private static func isName(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        isComponent(bytes, 0..<bytes.count) && !bytes.contains { $0 == 0 || $0 == 47 }
    }

    private static func isComponent(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Bool {
        let count = range.count
        guard count > 0, count <= maxComponentBytes else { return false }
        if bytes[range.lowerBound] != 46 { return true }
        return count > 2 || (count == 2 && bytes[range.lowerBound + 1] != 46)
    }

    private static func appendBytes(_ bytes: UnsafeBufferPointer<UInt8>, to data: inout Data) -> Bool {
        append(Int64(bytes.count), to: &data)
        guard bytes.count <= maxPayloadBytes - data.count else { return false }
        if !bytes.isEmpty { data.append(bytes) }
        return true
    }

    private static func append(_ value: Int64, to data: inout Data) {
        var rest = value
        while rest >= 128 {
            data.append(UInt8(truncatingIfNeeded: rest) | 0x80)
            rest >>= 7
        }
        data.append(UInt8(rest))
    }

    private struct Reader {
        let bytes: UnsafeBufferPointer<UInt8>
        private var offset = 0

        init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

        var remaining: Int { bytes.count - offset }

        mutating func readBytes(_ count: Int) -> UnsafeBufferPointer<UInt8>? {
            guard count <= remaining else { return nil }
            let start = offset
            offset += count
            return UnsafeBufferPointer(rebasing: bytes[start..<offset])
        }

        mutating func readCount(upTo limit: Int) -> Int? {
            guard let value = readInteger(), let count = Int(exactly: value), count <= limit else { return nil }
            return count
        }

        mutating func readInteger() -> Int64? {
            var result: Int64 = 0
            for shift in stride(from: 0, through: 56, by: 7) {
                guard offset < bytes.count else { return nil }
                let byte = bytes[offset]
                offset += 1
                result |= Int64(byte & 0x7f) << shift
                if byte < 0x80 { return shift == 0 || byte != 0 ? result : nil }
            }
            return nil
        }
    }
}
