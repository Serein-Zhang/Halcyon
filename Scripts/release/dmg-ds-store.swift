// Format references only; no third-party code included:
// - ds_store v1.3.4 and mac_alias v2.2.4 (Alastair Houghton/dmgbuild, MIT):
//   https://github.com/dmgbuild/ds_store/tree/v1.3.4
//   https://github.com/dmgbuild/mac_alias/tree/v2.2.4
// - Wim Lewis and Mark Mentovai, DSStoreFormat, in Mac-Finder-DSStore 1.00 (Perl 5 license):
//   https://metacpan.org/release/WIML/Mac-Finder-DSStore-1.00/view/DSStoreFormat.pod

import Foundation
import Darwin

enum DSStoreValue: Equatable {
    case long(UInt32)
    case shor(UInt16)
    case bool(Bool)
    case type(String)
    case blob(Data)
    case ustr(String)
    case comp(UInt64)
    case dutc(UInt64)
}

struct DSStoreRecord: Equatable {
    var name: String
    var code: String
    var value: DSStoreValue
}

struct DSStoreError: Error, CustomStringConvertible {
    let description: String
}

private struct DSStoreWriter {
    var data = Data()

    mutating func put<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    mutating func pad(to size: Int) {
        data.append(contentsOf: repeatElement(UInt8(0), count: size - data.count))
    }

    mutating func utf16(_ string: String) throws {
        guard let count = UInt32(exactly: string.utf16.count) else {
            throw DSStoreError(description: ".DS_Store string is too long")
        }
        put(count)
        for unit in string.utf16 { put(unit) }
    }
}

private struct DSStoreReader {
    let data: Data
    var position: Int
    let limit: Int

    var remaining: Int { limit - position }

    mutating func take(_ count: Int) throws -> Range<Int> {
        guard count >= 0, count <= remaining else {
            throw DSStoreError(description: "Truncated .DS_Store field at byte \(position)")
        }
        let start = position
        position += count
        return start..<position
    }

    mutating func get<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let range = try take(MemoryLayout<T>.size)
        return data.withUnsafeBytes { T(bigEndian: $0.loadUnaligned(fromByteOffset: range.lowerBound, as: type)) }
    }

    mutating func blob(_ count: Int) throws -> Data {
        let range = try take(count)
        let start = data.startIndex
        return Data(data[(start + range.lowerBound)..<(start + range.upperBound)])
    }

    mutating func utf16() throws -> String {
        let count = try get(UInt32.self)
        let range = try take(Int(count) * 2)
        let string = data.withUnsafeBytes { buffer in
            let units = stride(from: range.lowerBound, to: range.upperBound, by: 2).lazy.map {
                UInt16(bigEndian: buffer.loadUnaligned(fromByteOffset: $0, as: UInt16.self))
            }
            return String(validating: units, as: UTF16.self)
        }
        guard let string else { throw DSStoreError(description: "Invalid UTF-16 in .DS_Store") }
        return string
    }

    mutating func fourCC(ascii: Bool) throws -> String {
        let raw = try get(UInt32.self)
        let units = stride(from: 24, through: 0, by: -8).map { UInt16((raw >> $0) & 0xFF) }
        guard !ascii || units.allSatisfy({ $0 < 128 }) else {
            throw DSStoreError(description: "Non-ASCII .DS_Store record code")
        }
        return String(decoding: units, as: UTF16.self)
    }
}

enum DSStore {
    private static let pageSize = 0x1000
    private static let dsdbOffset = 0x20
    private static let allocatorCapacity = 1 << 31

    private struct Entry {
        let data: Data
        let leftChild: UInt32
    }

    static func encode(_ records: [DSStoreRecord]) throws -> Data {
        guard let recordCount = UInt32(exactly: records.count) else {
            throw DSStoreError(description: "Too many .DS_Store records")
        }
        let locale = Locale(identifier: "en_US_POSIX")
        let ordered = try records.map { record in
            (name: record.name.folding(options: .caseInsensitive, locale: locale),
             code: try fourCC(record.code, ascii: true), record: record)
        }.sorted {
            if $0.name.utf16.elementsEqual($1.name.utf16) { return $0.code < $1.code }
            return $0.name.utf16.lexicographicallyPrecedes($1.name.utf16)
        }
        var level = try ordered.map { Entry(data: try encodeRecord($0.record, code: $0.code), leftChild: 0) }
        var pages: [Data] = []
        var height: UInt32 = 0
        var lastChild: UInt32 = 0
        var root: UInt32 = 0

        // Build leaves first, moving one separator per page boundary to the next level.
        while true {
            var parents: [Entry] = []
            var start = 0
            let pointerSize = height == 0 ? 0 : 4
            while true {
                var end = start
                var size = 8
                while end < level.count {
                    let length = pointerSize + level[end].data.count
                    if length > pageSize - size { break }
                    size += length
                    end += 1
                }
                guard end > start || end == level.count else {
                    throw DSStoreError(description: "A .DS_Store record does not fit in a B-tree page")
                }
                // If possible, leave a record in the final page rather than promoting it.
                if end == level.count - 1, end - start >= 2 { end -= 1 }
                let hasSeparator = end < level.count
                let rightmost = hasSeparator ? level[end].leftChild : lastChild
                var page = DSStoreWriter()
                page.data.reserveCapacity(pageSize)
                page.put(rightmost)
                page.put(UInt32(end - start))
                for entry in level[start..<end] {
                    if pointerSize != 0 { page.put(entry.leftChild) }
                    page.data.append(entry.data)
                }
                page.pad(to: pageSize)
                root = UInt32(pages.count + 2) // Allocator block 0 and DSDB block 1 precede the pages.
                pages.append(page.data)
                guard hasSeparator else { break }
                parents.append(Entry(data: level[end].data, leftChild: root))
                start = end + 1
            }
            if parents.isEmpty { break }
            level = parents
            lastChild = root
            height += 1
        }

        let blockCount = pages.count + 2
        let paddedBlockCount = (blockCount + 255) & ~255
        // The free lists partition at most three aligned gaps; each has at most one
        // entry per size since each gap starts or ends at a power-of-two offset.
        let metadataCapacity = 8 + 4 * paddedBlockCount + 13 + 32 * 4 * 4
        let metadataBits = Int.bitWidth - (metadataCapacity - 1).leadingZeroBitCount
        let metadataSize = 1 << metadataBits
        let firstPage = max(pageSize, 2 * metadataSize)
        let lastPageEnd = firstPage + pages.count * pageSize
        guard lastPageEnd <= allocatorCapacity else {
            throw DSStoreError(description: ".DS_Store exceeds the buddy allocator address space")
        }

        var free = [[UInt32]](repeating: [], count: 32)
        func addFreeBlocks(from start: Int, to end: Int) {
            var offset = start
            while offset < end {
                let fit = Int.bitWidth - (end - offset).leadingZeroBitCount - 1
                let bits = min(fit, offset.trailingZeroBitCount)
                free[bits].append(UInt32(offset))
                offset += 1 << bits
            }
        }
        addFreeBlocks(from: 64, to: metadataSize)
        addFreeBlocks(from: 2 * metadataSize, to: firstPage)
        addFreeBlocks(from: lastPageEnd, to: allocatorCapacity)

        // Buddy offsets are relative to byte 4. Place metadata in a block aligned
        // to its size, and the DSDB in the 32-byte buddy of the file header.
        var out = DSStoreWriter()
        out.data.reserveCapacity(lastPageEnd + 4)
        out.put(UInt32(1))
        out.data.append(contentsOf: "Bud1".utf8)
        out.put(UInt32(metadataSize)) // Allocator metadata offset coincides with its block size.
        out.put(UInt32(metadataSize))
        out.put(UInt32(metadataSize))
        out.put(UInt32(0x100C)) // Opaque Buddy header fields seen in existing stores.
        out.put(UInt32(0x87))
        out.put(UInt32(0x200B))
        out.put(UInt32(0))

        out.put(root)
        out.put(height)
        out.put(recordCount)
        out.put(UInt32(pages.count))
        out.put(UInt32(pageSize))
        let metadataStart = metadataSize + 4
        out.pad(to: metadataStart)
        out.put(UInt32(blockCount))
        out.put(UInt32(0))
        out.put(UInt32(metadataSize | metadataBits))
        out.put(UInt32(dsdbOffset | 5))
        for index in pages.indices {
            out.put(UInt32((firstPage + index * pageSize) | pageSize.trailingZeroBitCount))
        }
        out.pad(to: metadataStart + 8 + 4 * paddedBlockCount)
        out.put(UInt32(1))
        out.put(UInt8(4))
        out.data.append(contentsOf: "DSDB".utf8)
        out.put(UInt32(1))
        for blocks in free {
            out.put(UInt32(blocks.count))
            for offset in blocks { out.put(offset) }
        }
        out.pad(to: firstPage + 4)
        for page in pages { out.data.append(page) }
        return out.data
    }

    static func decode(_ data: Data) throws -> [DSStoreRecord] {
        var header = DSStoreReader(data: data, position: 0, limit: data.count)
        guard try header.get(UInt32.self) == 1, try header.get(UInt32.self) == 0x42756431 else {
            throw DSStoreError(description: "Invalid .DS_Store Buddy header")
        }
        let offset = try header.get(UInt32.self)
        let size = try header.get(UInt32.self)
        guard try header.get(UInt32.self) == offset else {
            throw DSStoreError(description: "Mismatched .DS_Store Buddy root offsets")
        }
        _ = try header.take(16)

        func blockReader(offset: Int, size: Int) throws -> DSStoreReader {
            let start = offset + 4
            guard offset >= 32, size > 0, start < data.count else {
                throw DSStoreError(description: "Invalid .DS_Store block address")
            }
            // Some stores omit the last block's unused padding.
            return DSStoreReader(data: data, position: start, limit: min(start + size, data.count))
        }

        var allocator = try blockReader(offset: Int(offset), size: Int(size))
        let blockCount = Int(try allocator.get(UInt32.self))
        _ = try allocator.take(4)
        let addressStart = allocator.position
        _ = try allocator.take(((blockCount + 255) & ~255) * 4)
        let tocCount = try allocator.get(UInt32.self)
        guard tocCount <= allocator.remaining / 5 else {
            throw DSStoreError(description: "Invalid .DS_Store directory count")
        }
        var dsdbBlock: UInt32?
        for _ in 0..<tocCount {
            let length = Int(try allocator.get(UInt8.self))
            if length == 4 {
                let key = try allocator.get(UInt32.self)
                let block = try allocator.get(UInt32.self)
                if key == 0x44534442 { dsdbBlock = block } // DSDB
            } else {
                _ = try allocator.take(length + 4)
            }
        }
        guard let dsdbBlock else { throw DSStoreError(description: "Missing .DS_Store DSDB directory entry") }

        func readBlock(_ id: UInt32) throws -> DSStoreReader {
            guard id > 0, Int(id) < blockCount else {
                throw DSStoreError(description: "Invalid .DS_Store block number \(id)")
            }
            let address = data.withUnsafeBytes {
                UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: addressStart + Int(id) * 4, as: UInt32.self))
            }
            let width = Int(address & 0x1F)
            guard width >= 5 else { throw DSStoreError(description: "Invalid .DS_Store block size") }
            return try blockReader(offset: Int(address & ~0x1F), size: 1 << width)
        }

        var superblock = try readBlock(dsdbBlock)
        let root = try superblock.get(UInt32.self)
        _ = try superblock.take(16) // Statistics are not needed to traverse nodes.
        var visited = Set<UInt32>()
        var records: [DSStoreRecord] = []
        func visit(_ id: UInt32, depth: Int) throws {
            // A 2 GiB allocator cannot hold a valid balanced tree this deep.
            guard depth < 32, id != dsdbBlock, visited.insert(id).inserted else {
                throw DSStoreError(description: "Invalid .DS_Store B-tree topology")
            }
            var node = try readBlock(id)
            let rightmost = try node.get(UInt32.self)
            let count = try node.get(UInt32.self)
            let minimumLength = rightmost == 0 ? 13 : 17
            guard count <= node.remaining / minimumLength else {
                throw DSStoreError(description: "Invalid .DS_Store B-tree record count")
            }
            for _ in 0..<count {
                if rightmost != 0 {
                    let left = try node.get(UInt32.self)
                    try visit(left, depth: depth + 1)
                }
                try records.append(decodeRecord(&node))
            }
            if rightmost != 0 { try visit(rightmost, depth: depth + 1) }
        }
        try visit(root, depth: 0)
        return records
    }

    private static func fourCC(_ string: String, ascii: Bool) throws -> UInt32 {
        let scalars = string.unicodeScalars
        let limit: UInt32 = ascii ? 128 : 256
        guard scalars.count == 4, scalars.allSatisfy({ $0.value < limit }) else {
            throw DSStoreError(description: "Invalid .DS_Store four-character code: \(string)")
        }
        return scalars.reduce(0) { ($0 << 8) | $1.value }
    }

    private static func encodeRecord(_ record: DSStoreRecord, code: UInt32) throws -> Data {
        var out = DSStoreWriter()
        try out.utf16(record.name)
        out.put(code)
        switch record.value {
        case .long(let value):
            out.data.append(contentsOf: "long".utf8)
            out.put(value)
        case .shor(let value):
            out.data.append(contentsOf: "shor".utf8)
            out.put(UInt32(value))
        case .bool(let value):
            out.data.append(contentsOf: "bool".utf8)
            out.put(UInt8(value ? 1 : 0))
        case .type(let value):
            out.data.append(contentsOf: "type".utf8)
            try out.put(fourCC(value, ascii: false))
        case .blob(let value):
            guard let count = UInt32(exactly: value.count) else {
                throw DSStoreError(description: ".DS_Store blob is too large")
            }
            out.data.append(contentsOf: "blob".utf8)
            out.put(count)
            out.data.append(value)
        case .ustr(let value):
            out.data.append(contentsOf: "ustr".utf8)
            try out.utf16(value)
        case .comp(let value):
            out.data.append(contentsOf: "comp".utf8)
            out.put(value)
        case .dutc(let value):
            out.data.append(contentsOf: "dutc".utf8)
            out.put(value)
        }
        return out.data
    }

    private static func decodeRecord(_ reader: inout DSStoreReader) throws -> DSStoreRecord {
        let name = try reader.utf16()
        let code = try reader.fourCC(ascii: true)
        let type = try reader.fourCC(ascii: true)
        let value: DSStoreValue
        switch type {
        case "long": value = try .long(reader.get(UInt32.self))
        case "shor":
            let raw = try reader.get(UInt32.self)
            guard let short = UInt16(exactly: raw) else {
                throw DSStoreError(description: "Invalid .DS_Store shor padding")
            }
            value = .shor(short)
        case "bool": value = try .bool(reader.get(UInt8.self) != 0)
        case "type": value = try .type(reader.fourCC(ascii: false))
        case "blob":
            let count = Int(try reader.get(UInt32.self))
            value = try .blob(reader.blob(count))
        case "ustr": value = try .ustr(reader.utf16())
        case "comp": value = try .comp(reader.get(UInt64.self))
        case "dutc": value = try .dutc(reader.get(UInt64.self))
        default: throw DSStoreError(description: "Unknown .DS_Store value type: \(type)")
        }
        return DSStoreRecord(name: name, code: code, value: value)
    }
}

enum ClassicAlias {
    static func make(forFileAt url: URL, volumeURL: URL) throws -> Data {
        guard url.isFileURL, volumeURL.isFileURL else {
            throw DSStoreError(description: "An HFS+ alias requires file URLs")
        }
        let volumePath = try realPath(volumeURL.path)
        var filesystem = statfs()
        guard statfs(volumePath, &filesystem) == 0 else { throw posixError("statfs", volumePath, errno) }
        guard withUnsafeBytes(of: filesystem.f_fstypename, { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }) == "hfs" else {
            throw DSStoreError(description: "Alias volume is not HFS+: \(volumePath)")
        }
        let mountPath = withUnsafeBytes(of: filesystem.f_mntonname) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        guard try realPath(mountPath) == volumePath else {
            throw DSStoreError(description: "Alias volume URL is not a mount point: \(volumePath)")
        }

        // Resolve parent symlinks (including /tmp), but identify the target itself with lstat.
        let parentPath = try realPath(url.deletingLastPathComponent().path)
        let fileName = url.lastPathComponent
        let filePath = (parentPath == "/" ? "/" : parentPath + "/") + fileName
        let prefix = volumePath == "/" ? "/" : volumePath + "/"
        guard filePath.hasPrefix(prefix), !fileName.isEmpty, fileName != ".", fileName != ".." else {
            throw DSStoreError(description: "Alias target is outside the HFS+ volume: \(filePath)")
        }
        let volume = try metadata(volumePath)
        let target = try metadata(filePath)
        let parent = try metadata(parentPath)
        guard target.st_dev == volume.st_dev, parent.st_dev == volume.st_dev else {
            throw DSStoreError(description: "Alias target is on a different filesystem: \(filePath)")
        }
        let isDirectory = (target.st_mode & UInt16(S_IFMT)) == UInt16(S_IFDIR)
        let volumeInfo = try volumeAttributes(volumePath)
        let targetDate = try macDate(target.st_birthtimespec)

        let relative = String(filePath.dropFirst(prefix.count)).precomposedStringWithCanonicalMapping
        let parentName = (parentPath as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
        let name = fileName.precomposedStringWithCanonicalMapping
        var cnids = DSStoreWriter()
        var ancestorPath = parentPath
        var ancestor = parent
        // Store CNIDs from the immediate parent outward, excluding the volume root.
        while ancestorPath != volumePath {
            try cnids.put(cnid(ancestor))
            ancestorPath = (ancestorPath as NSString).deletingLastPathComponent
            if ancestorPath != volumePath { ancestor = try metadata(ancestorPath) }
        }
        let carbonPath = volumeInfo.name + ":" + relative.split(separator: "/").map {
            carbonName(String($0))
        }.joined(separator: ":\0")

        var alias = DSStoreWriter()
        alias.put(UInt32(0)) // Null user type.
        alias.put(UInt16(0)) // Total byte count, patched below.
        alias.put(UInt16(2))
        alias.put(UInt16(isDirectory ? 1 : 0))
        putPascal(carbonName(volumeInfo.name), width: 28, into: &alias)
        alias.put(volumeInfo.date.whole)
        alias.data.append(contentsOf: "H+".utf8)
        alias.put(UInt16(0)) // Fixed-disk volume kind.
        try alias.put(cnid(parent))
        putPascal(carbonName(name), width: 64, into: &alias)
        try alias.put(cnid(target))
        alias.put(targetDate.whole)
        if isDirectory {
            alias.pad(to: alias.data.count + 8)
        } else {
            let fileInfo = try attributes(
                filePath, common: UInt32(ATTR_CMN_FNDRINFO), size: 36, options: UInt32(FSOPT_NOFOLLOW)
            )
            // Finder info returns type then creator; the alias stores creator first.
            alias.data.append(contentsOf: fileInfo[8..<12])
            alias.data.append(contentsOf: fileInfo[4..<8])
        }
        alias.put(UInt16.max) // Relative levels from and to the alias, both unspecified (-1).
        alias.put(UInt16.max)
        alias.pad(to: alias.data.count + 16) // Volume flags, filesystem ID and reserved bytes.

        try putTag(0, Data(carbonName(parentName).utf8), into: &alias)
        var timestamps = DSStoreWriter()
        timestamps.put(volumeInfo.date.fixed)
        timestamps.put(targetDate.fixed)
        try putTag(16, timestamps.data.prefix(8), into: &alias)
        try putTag(17, timestamps.data.suffix(8), into: &alias)
        try putTag(1, cnids.data, into: &alias)
        try putTag(2, Data(carbonPath.utf8), into: &alias)
        try putUnicodeTag(14, carbonName(name), into: &alias)
        try putUnicodeTag(15, carbonName(volumeInfo.name), into: &alias)
        let posixPath = volumePath == "/" ? relative : "/" + relative
        try putTag(18, Data(posixPath.utf8), into: &alias)
        try putTag(19, Data(mountPath.precomposedStringWithCanonicalMapping.utf8), into: &alias)
        alias.put(UInt16.max)
        alias.put(UInt16(0))
        guard let length = Int16(exactly: alias.data.count) else {
            throw DSStoreError(description: "Classic Alias is too large")
        }
        var bigLength = length.bigEndian
        withUnsafeBytes(of: &bigLength) { alias.data.replaceSubrange(4..<6, with: $0) }
        return alias.data
    }

    private struct MacDate {
        let whole: UInt32
        let fixed: UInt64
    }

    private static func macDate(_ time: timespec) throws -> MacDate {
        let (seconds, overflow) = Int64(time.tv_sec).addingReportingOverflow(2_082_844_800)
        guard !overflow, let whole = UInt32(exactly: seconds), (0..<1_000_000_000).contains(time.tv_nsec) else {
            throw DSStoreError(description: "Creation date cannot be represented in a version 2 Alias")
        }
        let fraction = UInt64(time.tv_nsec) * 65536 / 1_000_000_000
        return MacDate(whole: whole, fixed: (UInt64(whole) << 16) | fraction)
    }

    private static func volumeAttributes(_ path: String) throws -> (name: String, date: MacDate) {
        let buffer = try attributes(path, common: UInt32(ATTR_CMN_CRTIME),
                                    volume: UInt32(ATTR_VOL_INFO) | UInt32(ATTR_VOL_NAME),
                                    size: 4 + MemoryLayout<timespec>.size + MemoryLayout<attrreference_t>.size + Int(MAXPATHLEN))
        return try buffer.withUnsafeBytes { raw in
            let refOffset = 4 + MemoryLayout<timespec>.size
            guard raw.count >= refOffset + MemoryLayout<attrreference_t>.size else {
                throw DSStoreError(description: "Missing HFS+ volume attributes")
            }
            let date = raw.loadUnaligned(fromByteOffset: 4, as: timespec.self)
            let reference = raw.loadUnaligned(fromByteOffset: refOffset, as: attrreference_t.self)
            let start = refOffset + Int(reference.attr_dataoffset)
            let end = start + Int(reference.attr_length)
            guard start >= refOffset + MemoryLayout<attrreference_t>.size, end > start, end <= raw.count,
                  raw[end - 1] == 0,
                  let name = String(validating: raw[start..<(end - 1)], as: UTF8.self), !name.isEmpty else {
                throw DSStoreError(description: "Invalid HFS+ volume name")
            }
            return (name.precomposedStringWithCanonicalMapping, try macDate(date))
        }
    }

    private static func attributes(_ path: String, common: UInt32, volume: UInt32 = 0,
                                   size: Int, options: UInt32 = 0) throws -> Data {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr = common
        request.volattr = volume
        var data = Data(count: size)
        let status = data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            Darwin.getattrlist(path, &request, buffer.baseAddress, size, options)
        }
        guard status == 0 else { throw posixError("getattrlist", path, errno) }
        let length = data.withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
        // Finder info is fixed at 32 bytes; a volume name follows its reference in a variable-length tail.
        let minimum = volume == 0 ? size : MemoryLayout<UInt32>.size
        guard length >= minimum, length <= size else {
            throw DSStoreError(description: "Invalid HFS+ attributes for \(path)")
        }
        data.count = length
        return data
    }

    private static func metadata(_ path: String) throws -> stat {
        var info = stat()
        guard Darwin.lstat(path, &info) == 0 else { throw posixError("lstat", path, errno) }
        return info
    }

    private static func realPath(_ path: String) throws -> String {
        guard let resolved = Darwin.realpath(path, nil) else { throw posixError("realpath", path, errno) }
        defer { free(resolved) }
        guard let string = String(validatingUTF8: resolved) else {
            throw DSStoreError(description: "Invalid UTF-8 path: \(path)")
        }
        return string
    }

    private static func posixError(_ operation: String, _ path: String, _ code: Int32) -> DSStoreError {
        DSStoreError(description: "\(operation)(\(path)): \(String(cString: strerror(code)))")
    }

    private static func cnid(_ info: stat) throws -> UInt32 {
        guard let id = UInt32(exactly: info.st_ino) else {
            throw DSStoreError(description: "HFS+ CNID is outside the classic Alias range")
        }
        return id
    }

    private static func carbonName(_ name: String) -> String {
        name.replacingOccurrences(of: ":", with: "/")
    }

    private static func putPascal(_ text: String, width: Int, into out: inout DSStoreWriter) {
        let end = out.data.count + width
        let bytes = text.utf8
        var count = min(width - 1, bytes.count)
        var cursor = bytes.index(bytes.startIndex, offsetBy: count)
        // Do not cut a UTF-8 character in half in the legacy name fields.
        while cursor != bytes.endIndex, bytes[cursor] & 0xC0 == 0x80 {
            bytes.formIndex(before: &cursor)
            count -= 1
        }
        out.put(UInt8(count))
        out.data.append(contentsOf: bytes[..<cursor])
        out.pad(to: end)
    }

    private static func putTag(_ tag: UInt16, _ data: Data, into out: inout DSStoreWriter) throws {
        guard let count = Int16(exactly: data.count) else {
            throw DSStoreError(description: "Classic Alias tag \(tag) is too large")
        }
        out.put(tag)
        out.put(count)
        out.data.append(data)
        if data.count & 1 != 0 { out.put(UInt8(0)) }
    }

    private static func putUnicodeTag(_ tag: UInt16, _ text: String, into out: inout DSStoreWriter) throws {
        let units = text.utf16
        guard units.count <= (Int(Int16.max) - 2) / 2 else {
            throw DSStoreError(description: "Classic Alias Unicode name is too long")
        }
        var encoded = DSStoreWriter()
        encoded.put(UInt16(units.count))
        for unit in units { encoded.put(unit) }
        try putTag(tag, encoded.data, into: &out)
    }
}
