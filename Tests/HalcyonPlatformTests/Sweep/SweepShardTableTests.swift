import Foundation
import Testing

@testable import HalcyonPlatform

@Suite struct SweepShardTableTests {
    private static let empty = SweepIndexShard(usage: .zero, items: 0, directories: [])

    @Test func roundTripsRootUnicodePathsAndFullWidthTotals() throws {
        let decomposed = "林/e\u{301}"
        let entries: [String: SweepIndexShard] = [
            "": SweepIndexShard(usage: SweepUsage(allocated: .max, logical: 1 << 40),
                                items: .max, directories: ["林", "木"]),
            "林": SweepIndexShard(usage: SweepUsage(allocated: 512, logical: 128), items: 1,
                                 directories: ["e\u{301}"]),
            decomposed: Self.empty,
            "木": Self.empty,
        ]
        let encoded = try #require(SweepShardTable.encode(entries))
        // A slice need not have a zero-based Data index.
        var padded = Data([0])
        padded.append(encoded)
        let restored = try #require(SweepShardTable.decode(padded.dropFirst()))
        #expect(Set(restored.keys) == Set(entries.keys))
        for (path, expected) in entries {
            let shard = try #require(restored[path])
            #expect(shard.usage == expected.usage)
            #expect(shard.items == expected.items)
            #expect(shard.directories.map { Array($0.utf8) } == expected.directories.map { Array($0.utf8) })
        }
        let restoredName = try #require(restored.keys.first { $0 == decomposed })
        #expect(restoredName.utf8.elementsEqual(decomposed.utf8))
    }

    @Test func deepSharedPrefixesAreNotRepeatedOnDisk() throws {
        let base = String(repeating: "deep-directory/", count: 32)
        let entries = Dictionary(uniqueKeysWithValues: (0..<1_024).map { (base + "dir-\($0)", Self.empty) })
        let encoded = try #require(SweepShardTable.encode(entries))
        #expect(encoded.count < entries.keys.reduce(0) { $0 + $1.utf8.count } / 8)
        let restored = try #require(SweepShardTable.decode(encoded))
        #expect(Set(restored.keys) == Set(entries.keys))
    }

    @Test func syntaxDecodingDoesNotFabricateMissingChildRows() throws {
        let incomplete = ["": SweepIndexShard(usage: .zero, items: 1, directories: ["missing"])]
        let encoded = try #require(SweepShardTable.encode(incomplete))
        let decoded = try #require(SweepShardTable.decode(encoded))
        #expect(decoded[""]?.directories == ["missing"])
        #expect(decoded["missing"] == nil)
    }

    @Test func rejectsEveryTruncatedPrefixAndTrailingBytes() throws {
        var encoded = try #require(SweepShardTable.encode([
            "foo": SweepIndexShard(usage: SweepUsage(allocated: 4_096, logical: 123),
                                  items: 3, directories: ["bar", "目录"]),
            "foo/bar": Self.empty,
        ]))
        for end in encoded.indices {
            #expect(SweepShardTable.decode(encoded.prefix(end)) == nil)
        }
        encoded.append(0)
        #expect(SweepShardTable.decode(encoded) == nil)
    }

    @Test(arguments: [".", "..", "/root", "root/", "a//b", "a/./b", "a/../b", "a\u{0}b"])
    func rejectsInvalidRelativePaths(_ path: String) {
        #expect(SweepShardTable.encode([path: Self.empty]) == nil)
        #expect(SweepShardTable.decode(Wire.table([Wire.row(suffix: Array(path.utf8))])) == nil)
    }

    @Test(arguments: ["", ".", "..", "a/b", "/\u{301}", "a\u{0}b"])
    func rejectsInvalidChildNames(_ name: String) {
        #expect(SweepShardTable.encode(["": SweepIndexShard(usage: .zero, items: 0, directories: [name])]) == nil)
        #expect(SweepShardTable.decode(Wire.table([Wire.row(children: [Array(name.utf8)])])) == nil)
    }

    @Test func rejectsMalformedWireFieldsAndDuplicates() {
        let a = Wire.row(suffix: [97])
        let rowFixtures = [
            [Wire.row(prefix: 1)],                              // Prefix without a preceding key.
            [a, Wire.row(prefix: 2, suffix: [98])],             // Prefix longer than preceding key.
            [a, Wire.row(prefix: 1)],                           // Duplicate reconstructed key.
            [Wire.row(suffix: [98]), a],                        // Out-of-order keys.
            [Wire.row(suffix: Array("e\u{301}".utf8)), Wire.row(suffix: Array("é".utf8))],
            [Wire.row(suffix: [0xff])],                          // Invalid path UTF-8.
            [Wire.row(children: [[0xff]])],                      // Invalid child UTF-8.
            [Wire.row(children: [[97], [97]])],                  // Duplicate child name.
            [Wire.row(allocated: [0x80, 0])],                     // Nonminimal varint.
            [Wire.row(allocated: Array(repeating: 0x80, count: 9) + [1])], // Int64 overflow.
        ]
        for rows in rowFixtures {
            #expect(SweepShardTable.decode(Wire.table(rows)) == nil)
        }
        #expect(SweepShardTable.decode(Data([2, 0])) == nil)
        #expect(SweepShardTable.decode(Data(count: 16 * 1_024 * 1_024 + 1)) == nil)
    }

    @Test func rejectsNegativeMeasuresAndDuplicateChildrenOnEncode() {
        var usage = SweepUsage.zero
        usage.allocated = -1
        #expect(SweepShardTable.encode(["": SweepIndexShard(usage: usage, items: 0, directories: [])]) == nil)
        usage = .zero
        usage.logical = -1
        #expect(SweepShardTable.encode(["": SweepIndexShard(usage: usage, items: 0, directories: [])]) == nil)
        #expect(SweepShardTable.encode(["": SweepIndexShard(usage: .zero, items: -1, directories: [])]) == nil)
        let alias = SweepIndexShard(usage: .zero, items: 2, directories: ["é", "e\u{301}"])
        #expect(SweepShardTable.encode(["": alias]) == nil)
    }

    @Test func enforcesPathComponentAndDepthLimits() throws {
        let component = String(repeating: "a", count: 1_023)
        let longestPath = [component, component, component, String(component.dropLast()), "a"].joined(separator: "/")
        let deepestPath = Array(repeating: "x", count: 96).joined(separator: "/")
        let valid = [longestPath: Self.empty, deepestPath: Self.empty]
        let encoded = try #require(SweepShardTable.encode(valid))
        let decoded = try #require(SweepShardTable.decode(encoded))
        #expect(Set(decoded.keys) == Set(valid.keys))

        for path in [component + "a", longestPath + "a", deepestPath + "/x"] {
            #expect(SweepShardTable.encode([path: Self.empty]) == nil)
            #expect(SweepShardTable.decode(Wire.table([Wire.row(suffix: Array(path.utf8))])) == nil)
        }
        #expect(SweepShardTable.decode(Wire.table([Wire.row(children: [Array((component + "a").utf8)])])) == nil)
    }

    @Test func limitsDirectoryRowsAndReferencesAcrossTheTable() throws {
        let entries = Dictionary(uniqueKeysWithValues: (0...65_536).map { ("\($0)", Self.empty) })
        #expect(SweepShardTable.encode(entries) == nil)
        var atLimit = Data([1])
        let countBytes = Wire.integer(65_536)
        atLimit.append(contentsOf: countBytes)
        for index in 0..<65_536 {
            atLimit.append(contentsOf: Wire.row(suffix: Array(String(100_000 + index).utf8)))
        }
        #expect(SweepShardTable.decode(atLimit)?.count == 65_536)
        atLimit.replaceSubrange(1..<(1 + countBytes.count), with: Wire.integer(65_537))
        atLimit.append(contentsOf: Wire.row(suffix: Array("165536".utf8)))
        #expect(SweepShardTable.decode(atLimit) == nil)

        let children = (0..<65_536).map { String($0) }
        let full = SweepIndexShard(usage: .zero, items: children.count, directories: children)
        var encoded = try #require(SweepShardTable.encode(["a": full]))
        #expect(SweepShardTable.decode(encoded)?["a"]?.directories.count == children.count)
        let extra = SweepIndexShard(usage: .zero, items: 1, directories: ["e"])
        #expect(SweepShardTable.encode(["a": full, "b": extra]) == nil)
        encoded[1] = 2
        encoded.append(contentsOf: Wire.row(suffix: [98], children: [[101]]))
        #expect(SweepShardTable.decode(encoded) == nil)
    }

    @Test func capsTheExpandedKeyBytesEvenWhenSuffixesAreTiny() {
        let component = String(repeating: "p", count: 1_023)
        let base = [component, component, component, String(component.dropLast(6)), ""].joined(separator: "/")
        let prefixCount = base.utf8.count
        let rowCount = (64 * 1_024 * 1_024 / 4_096) + 1
        var encoded = Data([1])
        encoded.append(contentsOf: Wire.integer(rowCount))
        encoded.append(contentsOf: Wire.row(suffix: Array((base + "100000").utf8)))
        for index in 1..<rowCount {
            encoded.append(contentsOf: Wire.row(prefix: prefixCount, suffix: Array(String(100_000 + index).utf8)))
        }
        #expect(SweepShardTable.decode(encoded) == nil)
    }

    private enum Wire {
        static func integer(_ value: Int) -> [UInt8] {
            var rest = value
            var bytes: [UInt8] = []
            while rest > 127 {
                bytes.append(0x80 | UInt8(rest % 128))
                rest /= 128
            }
            bytes.append(UInt8(rest))
            return bytes
        }

        static func table(_ rows: [[UInt8]]) -> Data {
            Data([1] + integer(rows.count) + rows.flatMap { $0 })
        }

        static func row(prefix: Int = 0, suffix: [UInt8] = [], allocated: [UInt8] = [0],
                        children: [[UInt8]] = []) -> [UInt8] {
            var bytes = integer(prefix)
            bytes += integer(suffix.count)
            bytes += suffix
            bytes += allocated
            bytes += [0, 0] // Logical bytes, item count.
            bytes += integer(children.count)
            for child in children {
                bytes += integer(child.count)
                bytes += child
            }
            return bytes
        }
    }
}
