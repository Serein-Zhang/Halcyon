import CryptoKit
import Darwin

/// Inventory candidates are process-local. Trash/undo also accepts legacy ordered
/// digests, but never compares a digest made with a different encoding.
enum SweepDigestVersion: Sendable {
    case legacy
    case directoryV1
}

/// v1 commits to each immediate leaf and child directory, with bytewise ordering,
/// explicit domains, length-prefixed names and fixed little-endian metadata.
enum SweepTreeDigest {
    struct Leaves {
        private var offsets: [Range<Int>] = []
        private var bytes: [UInt8] = []

        mutating func append(_ name: UnsafePointer<CChar>, length: Int, identity: SweepIdentity) {
            let start = bytes.count
            let size = UInt32(length).littleEndian
            withUnsafeBytes(of: size) { bytes.append(contentsOf: $0) }
            bytes.append(contentsOf: UnsafeRawBufferPointer(start: name, count: length))
            identityBytes(identity) { bytes.append(contentsOf: $0) }
            offsets.append(start..<bytes.count)
        }

        mutating func finalize() -> SHA256Digest {
            finalize(checking: {})
        }

        mutating func finalize(checking: () throws -> Void) rethrows -> SHA256Digest {
            let encoded = bytes
            var comparisons = 0
            try offsets.sort {
                comparisons += 1
                if comparisons & 2_047 == 0 { try checking() }
                return encoded[($0.lowerBound + 4)..<($0.upperBound - identitySize)].lexicographicallyPrecedes(
                    encoded[($1.lowerBound + 4)..<($1.upperBound - identitySize)])
            }
            var hash = SHA256()
            var domain: UInt8 = 1
            withUnsafeBytes(of: &domain) { hash.update(bufferPointer: $0) }
            try encoded.withUnsafeBytes { data in
                for (i, range) in offsets.enumerated() {
                    if i & 2_047 == 2_047 { try checking() }
                    hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: data[range]))
                }
            }
            return hash.finalize()
        }
    }

    struct Child: Sendable {
        let name: [CChar]
        let metadata: SHA256Digest
        let digest: SHA256Digest
    }

    private static func ordered(_ lhs: [CChar], _ rhs: [CChar]) -> Bool {
        lhs.lexicographicallyPrecedes(rhs) { UInt8(bitPattern: $0) < UInt8(bitPattern: $1) }
    }

    private static let identitySize = 14 * MemoryLayout<Int64>.size

    private static func identityBytes(_ identity: SweepIdentity, _ use: (UnsafeRawBufferPointer) -> Void) {
        let fields = (
            identity.device.littleEndian, identity.inode.littleEndian, identity.generation.littleEndian,
            identity.mode.littleEndian, identity.flags.littleEndian, identity.size.littleEndian,
            identity.blocks.littleEndian, identity.links.littleEndian, identity.modificationSeconds.littleEndian,
            identity.modificationNanos.littleEndian, identity.changeSeconds.littleEndian, identity.changeNanos.littleEndian,
            identity.birthSeconds.littleEndian, identity.birthNanos.littleEndian
        )
        withUnsafeBytes(of: fields, use)
    }

    static func directoryMetadata(name: [CChar], identity: SweepIdentity) -> SHA256Digest {
        var hash = SHA256()
        var domain: UInt8 = 3
        let count = name.count - 1
        let size = UInt32(count).littleEndian
        withUnsafeBytes(of: &domain) { hash.update(bufferPointer: $0) }
        withUnsafeBytes(of: size) { hash.update(bufferPointer: $0) }
        name.withUnsafeBytes { hash.update(bufferPointer: UnsafeRawBufferPointer(start: $0.baseAddress, count: count)) }
        identityBytes(identity) { hash.update(bufferPointer: $0) }
        return hash.finalize()
    }

    static func directory(_ leaves: SHA256Digest, children: inout [Child]) -> SHA256Digest {
        directory(leaves, children: &children, checking: {})
    }

    static func directory(_ leaves: SHA256Digest, children: inout [Child], checking: () throws -> Void) rethrows -> SHA256Digest {
        var comparisons = 0
        try children.sort {
            comparisons += 1
            if comparisons & 2_047 == 0 { try checking() }
            return ordered($0.name, $1.name)
        }
        var hash = SHA256()
        var domain: UInt8 = 2
        withUnsafeBytes(of: &domain) { hash.update(bufferPointer: $0) }
        leaves.withUnsafeBytes { hash.update(bufferPointer: $0) }
        for (i, child) in children.enumerated() {
            if i & 2_047 == 2_047 { try checking() }
            child.metadata.withUnsafeBytes { hash.update(bufferPointer: $0) }
            child.digest.withUnsafeBytes { hash.update(bufferPointer: $0) }
        }
        return hash.finalize()
    }
}
