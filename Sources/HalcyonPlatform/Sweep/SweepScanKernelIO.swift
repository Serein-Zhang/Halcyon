import CryptoKit
import Darwin
import Darwin.sys.vnode
import Foundation

extension SweepScanKernel {
    private static let typeDirectory = fsobj_type_t(VDIR.rawValue)
    private static let typeFile = fsobj_type_t(VREG.rawValue)
    private static let protectedFlags = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | SF_RESTRICTED | SF_NOUNLINK)
    private static let namespaceFlags = UInt32(SF_FIRMLINK) | UInt32(SF_SYNTHETIC)
    private static let exceptionalFlags = UInt32(UF_COMPRESSED | UF_DATAVAULT) | namespaceFlags
    private static let header = 4 + MemoryLayout<attribute_set_t>.size
    private static let required = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
    private static let words = attrgroup_t(ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_FLAGS)
    private static let inodeBit = attrgroup_t(ATTR_CMN_FILEID)
    private static let errorBit = attrgroup_t(ATTR_CMN_ERROR)
    private static let linkBit = attrgroup_t(ATTR_FILE_LINKCOUNT)
    private static let sizes = attrgroup_t(ATTR_FILE_ALLOCSIZE | ATTR_FILE_DATALENGTH)

    /// The prototype's small bulk request for untracked rows. Identity-bearing rows use
    /// the existing native-size decoder, and exceptional or ambiguous rows use live stat.
    private struct Row {
        let bytes: Int
        let name: UnsafePointer<CChar>
        let length: Int
        var type: fsobj_type_t = 0
        var inode: UInt64 = 0
        var flags: UInt32 = 0
        var usage: SweepUsage?
        var identity: SweepIdentity?
        var hint: SweepDirectoryHint?

        init(_ name: UnsafePointer<CChar>, _ length: Int) {
            self.name = name
            self.length = length
            bytes = 0
        }

        init(_ row: SweepBulkDirectory.Row, buffer: UnsafeRawPointer) {
            bytes = row.byteCount
            name = buffer.advanced(by: row.nameOffset).assumingMemoryBound(to: CChar.self)
            length = Int(row.nameLength)
            hint = row.directoryHint
            identity = row.identity
            if row.isDirectory {
                type = typeDirectory
                if let hint {
                    inode = UInt64(bitPattern: hint.inode)
                    flags = UInt32(hint.flags)
                }
            } else if let identity {
                type = typeFile
                inode = UInt64(bitPattern: identity.inode)
                flags = UInt32(identity.flags)
                usage = identity.usage
            }
        }

        init?(_ base: UnsafeRawPointer, available: Int, hasNext: Bool, device: dev_t) {
            let minimum = header + MemoryLayout<attrreference_t>.size + 4
            guard available >= minimum else { return nil }
            bytes = Int(base.loadUnaligned(as: UInt32.self))
            guard bytes >= minimum, bytes <= available, !hasNext || bytes.isMultiple(of: 8) else { return nil }
            let returned = base.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
            let common = returned.commonattr
            guard common & required == required, common & ~(required | words | inodeBit | errorBit) == 0,
                  returned.volattr == 0, returned.dirattr == 0, returned.fileattr & ~(linkBit | sizes) == 0,
                  returned.forkattr == 0 else { return nil }
            let hasError = common & errorBit != 0
            let referenceOffset = header + (hasError ? 4 : 0)
            var offset = referenceOffset + MemoryLayout<attrreference_t>.size
            let fixedEnd = offset + (common & words).nonzeroBitCount * 4 + (common & inodeBit == 0 ? 0 : 8)
                + (returned.fileattr & linkBit == 0 ? 0 : 4) + (returned.fileattr & sizes).nonzeroBitCount * 8
            guard fixedEnd <= bytes else { return nil }
            let reference = base.loadUnaligned(fromByteOffset: referenceOffset, as: attrreference_t.self)
            let start = referenceOffset + Int(reference.attr_dataoffset)
            let count = Int(reference.attr_length)
            guard start >= fixedEnd, start < bytes, count > 1, count <= bytes - start,
                  count <= MemoryLayout.size(ofValue: dirent().d_name),
                  base.load(fromByteOffset: start + count - 1, as: UInt8.self) == 0 else { return nil }
            name = base.advanced(by: start).assumingMemoryBound(to: CChar.self)
            length = count - 1
            if hasError, base.loadUnaligned(fromByteOffset: header, as: UInt32.self) != 0 { return }
            let hasDevice = common & attrgroup_t(ATTR_CMN_DEVID) != 0
            let actualDevice = hasDevice ? base.loadUnaligned(fromByteOffset: offset, as: dev_t.self) : 0
            if hasDevice { offset += 4 }
            if common & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
                type = base.loadUnaligned(fromByteOffset: offset, as: fsobj_type_t.self)
                offset += 4
            }
            if common & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
                flags = base.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                offset += 4
            }
            if common & inodeBit != 0 {
                inode = base.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
                offset += 8
            }
            guard type == typeFile, common & words == words, actualDevice == device, inode != 0,
                  flags & exceptionalFlags == 0, returned.fileattr == linkBit | sizes,
                  base.loadUnaligned(fromByteOffset: offset, as: UInt32.self) == 1 else { return }
            let allocation = base.loadUnaligned(fromByteOffset: offset + 4, as: Int64.self)
            let size = base.loadUnaligned(fromByteOffset: offset + 12, as: Int64.self)
            guard size >= 0, allocation >= size, allocation <= Int64.max - 511 else { return }
            usage = SweepUsage(allocated: (allocation / 512 + (allocation % 512 == 0 ? 0 : 1)) * 512, logical: size)
        }
    }

    private struct DirectoryAttributes {
        private static let common = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
            | attrgroup_t(ATTR_CMN_FSID | ATTR_CMN_FILEID | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME | ATTR_CMN_FLAGS)
        let fsid: (Int32, Int32)
        let inode: UInt64
        let allocated: Int64
        let modification: timespec
        let change: timespec
        let flags: UInt32

        init?(_ fd: Int32) {
            let directory = attrgroup_t(ATTR_DIR_ALLOCSIZE)
            var request = attrlist()
            request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            request.commonattr = Self.common
            request.dirattr = directory
            var storage = SIMD16<UInt64>()
            let status = withUnsafeMutableBytes(of: &storage) { bytes in
                fgetattrlist(fd, &request, bytes.baseAddress!, bytes.count, UInt32(FSOPT_RETURN_REALDEV))
            }
            guard status == 0 else { return nil }
            let observed = withUnsafeBytes(of: &storage) { bytes -> Self? in
                let length = bytes.loadUnaligned(as: UInt32.self)
                let mask = bytes.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
                guard length == header + 60, mask.commonattr == Self.common, mask.dirattr == directory else { return nil }
                return Self(fsid: bytes.loadUnaligned(fromByteOffset: header, as: fsid_t.self).val,
                            inode: bytes.loadUnaligned(fromByteOffset: header + 44, as: UInt64.self),
                            allocated: bytes.loadUnaligned(fromByteOffset: header + 52, as: Int64.self),
                            modification: bytes.loadUnaligned(fromByteOffset: header + 8, as: timespec.self),
                            change: bytes.loadUnaligned(fromByteOffset: header + 24, as: timespec.self),
                            flags: bytes.loadUnaligned(fromByteOffset: header + 40, as: UInt32.self))
            }
            guard let observed else { return nil }
            self = observed
        }

        private init(fsid: (Int32, Int32), inode: UInt64, allocated: Int64, modification: timespec, change: timespec,
                     flags: UInt32) {
            self.fsid = fsid
            self.inode = inode
            self.allocated = allocated
            self.modification = modification
            self.change = change
            self.flags = flags
        }

        func matches(_ current: stat) -> Bool {
            inode == current.st_ino && flags == current.st_flags
                && modification.tv_sec == current.st_mtimespec.tv_sec && modification.tv_nsec == current.st_mtimespec.tv_nsec
                && change.tv_sec == current.st_ctimespec.tv_sec && change.tv_nsec == current.st_ctimespec.tv_nsec
        }
    }

    private func stillNames(_ job: Job, identity: SweepIdentity) -> Bool {
        guard let route = job.route.parent else { return true }
        let fd = job.parent?.fd ?? route.reopen(root: rootFD)
        guard fd >= 0 else { return false }
        defer { if job.parent == nil { _ = close(fd) } }
        return job.route.name.withUnsafeBufferPointer {
            (try? SweepIdentity.read(fd, $0.baseAddress!)) == identity
        }
    }

    private func childOutline(_ row: Row, in parent: Outline?, kind: SweepNode.Kind, depth: Int) -> Outline? {
        guard let parent, parent.showChildren else { return nil }
        let name = String(cString: row.name)
        let path = parent.path == "/" ? "/" + name : parent.path + "/" + name
        let directory = kind == .folder
        let policy = parent.policy.child(name, parent: parent.path, isDirectory: directory, running: applications)
        let actual = directory && SweepClassification.isPackage(name) ? .package : kind
        return Outline(parent: parent, name: name, path: path, kind: actual, policy: policy,
                       showChildren: actual == .folder
                           && (depth < Self.visibleDepth || visibleDepthPolicy.remainingDepth(at: path) > 0
                               || policy.listsOwners || policy.inspectChildren))
    }

    private func privacyMayBlockDirectory(named name: UnsafePointer<CChar>) -> Bool {
        guard let privacy, !privacy.hasFullDiskAccess else { return false }
        return privacy.mayBlockDirectory(named: name)
    }

    private func privacyBlockedPath(for route: Route) -> String? {
        guard route.parent != nil,
              route.name.withUnsafeBufferPointer({ name in
                  guard let baseAddress = name.baseAddress else { return false }
                  return privacyMayBlockDirectory(named: baseAddress)
              }),
              let privacy else { return nil }
        let path = route.path(from: rootPath)
        return privacy.blocks(path) ? path : nil
    }


    func scan(_ job: Job, scheduler: Scheduler, buffer: UnsafeMutableRawPointer, lane: inout Lane,
              localShallow: inout [Job], localDeep: inout [Job],
              focusedLocalShallow: inout [Job], focusedLocalDeep: inout [Job]) -> Bool {
        var direct = Summary(items: 1)
        var openedIdentity: SweepIdentity?
        var leaves: SweepTreeDigest.Leaves? = job.digest ? .init() : nil
        var hit: SweepIndexHit?
        var progressItems = 0
        var progressUsage = SweepUsage.zero
        var previewDirect = Summary()
        var top: Outline?
        if scheduler.reportsProgress {
            var node = job.bucket
            while let parent = node.parent, parent.parent != nil { node = parent }
            top = node
        }
        var retained: [(Outline, Summary, SweepIdentity?)] = []
        var unrankedLeaves: [PartialLeaf] = []
        var omitted = Summary()
        func addPreview(_ snapshot: inout Snapshot, finished: Bool) {
            snapshot.current = job.bucket.path
            if let outline = job.outline {
                snapshot.partial[outline] = PartialDirectory(
                    direct: direct,
                    leaves: retained.map { PartialLeaf(outline: $0.0, summary: $0.1) },
                    unrankedLeaves: unrankedLeaves,
                    omitted: omitted,
                    finished: finished,
                    unavailable: lane.unavailable.contains(outline))
            } else {
                let delta = direct.delta(since: previewDirect)
                if delta.items > 0 || delta.usage.allocated > 0 || delta.usage.logical > 0 || delta.hasSize
                    || delta.protected || delta.running || delta.trashOnly || delta.incomplete || delta.uncacheable {
                    snapshot.hidden[job.bucket, default: .init()].merge(delta)
                }
                previewDirect = direct
            }
        }
        defer {
            if direct.incomplete { lane.abandonedDirectories += 1 }
            else { lane.processedDirectories += 1 }
            lane.buckets[job.bucket, default: .init()].merge(direct)
            for (child, summary, identity) in retained {
                lane.buckets[child] = summary
                if let identity { lane.identities[child] = identity }
            }
            if omitted.items > 0 { lane.omitted[job.bucket] = omitted }
            if let trace = job.trace {
                let local: SHA256Digest? = if direct.incomplete || direct.protected || scheduler.stopped.withLock({ $0 }) {
                    nil
                } else {
                    try? leaves?.finalize(checking: {
                        if scheduler.stopped.withLock({ $0 }) { throw CancellationError() }
                    })
                }
                let metadata = trace.parent != nil && local != nil ? openedIdentity.map {
                    SweepTreeDigest.directoryMetadata(name: trace.name, identity: $0)
                } : nil
                lane.traced.append(Traced(trace: trace, directHash: local, metadata: metadata))
                if trace.cache || trace.parent?.cache == true {
                    lane.indexed.append(Indexed(trace: trace, route: job.route, direct: direct, hit: hit))
                }
            }
            if let top {
                var delta = direct
                delta.items -= progressItems
                delta.usage = SweepUsage(allocated: direct.usage.allocated - progressUsage.allocated,
                                         logical: direct.usage.logical - progressUsage.logical)
                lane.addProgress(delta, top: top)
                lane.pendingDirectories += 1
                let first = lane.pendingItems >= 128 && scheduler.claimFirstProgress()
                if first || lane.pendingItems >= 4_096 || lane.pendingDirectories >= 16
                    || (job.route.depth == 0 && !retained.isEmpty) {
                    addPreview(&lane.pending, finished: false)
                    scheduler.publish(&lane.pending, first: first)
                    lane.pendingItems = 0
                    lane.pendingDirectories = 0
                }
            }
            if scheduler.reportsProgress {
                var finalProgress = Snapshot()
                addPreview(&finalProgress, finished: true)
                scheduler.publish(&finalProgress)
            }
        }
        if let path = privacyBlockedPath(for: job.route) {
            lane.error(EACCES, path)
            direct.protected = true
            direct.incomplete = true
            direct.uncacheable = true
            if let outline = job.outline { lane.unavailable.insert(outline) }
            return direct.incomplete
        }
        let fd: Int32
        if let parent = job.parent {
            fd = job.route.name.withUnsafeBufferPointer { openat(parent.fd, $0.baseAddress!, sweepDirectoryFlags) }
        } else {
            fd = job.route.reopen(root: rootFD)
        }
        if fd < 0 {
            let code = errno
            lane.error(code, job.route.path(from: rootPath))
            direct.protected = true
            direct.incomplete = true
            direct.uncacheable = true
            if let parent = job.route.parent {
                let parentFD = job.parent?.fd ?? parent.reopen(root: rootFD)
                if parentFD >= 0 {
                    defer { if job.parent == nil { _ = close(parentFD) } }
                    var original = stat()
                    let found = job.route.name.withUnsafeBufferPointer {
                        fstatat(parentFD, $0.baseAddress!, &original, AT_SYMLINK_NOFOLLOW)
                    }
                    if found == 0, original.st_dev == device, original.st_mode & S_IFMT == S_IFDIR,
                       job.expectedInode == 0 || job.expectedInode == original.st_ino {
                        let identity = SweepIdentity(original)
                        direct.hasSize = true
                        direct.usage = identity.usage
                        if let outline = job.outline { lane.identities[outline] = identity }
                    }
                }
            }
            if let outline = job.outline, !direct.hasSize { lane.unavailable.insert(outline) }
            return direct.incomplete
        }
        var owner: Descriptor?
        defer { if owner == nil { _ = close(fd) }; withExtendedLifetime(owner) {} }
        let attrs = bulkDevice != nil ? DirectoryAttributes(fd) : nil
        if let attrs {
            guard attrs.fsid == (volume.devicePart, volume.typePart) else {
                lane.mounts += 1
                direct.incomplete = true; direct.protected = true; direct.uncacheable = true
                if let outline = job.outline { lane.unavailable.insert(outline) }
                return direct.incomplete
            }
        } else {
            var physical = statfs()
            guard fstatfs(fd, &physical) == 0 else {
                lane.error(errno, job.route.path(from: rootPath))
                direct.incomplete = true; direct.protected = true; direct.uncacheable = true
                if let outline = job.outline { lane.unavailable.insert(outline) }
                return direct.incomplete
            }
            guard SweepTraversalVolume(physical) == volume else {
                lane.mounts += 1
                direct.incomplete = true; direct.protected = true; direct.uncacheable = true
                if let outline = job.outline { lane.unavailable.insert(outline) }
                return direct.incomplete
            }
        }
        let needIdentity = attrs == nil || attrs?.allocated != 0 || job.outline != nil || job.digest
            || (job.trace?.cache == true && indexReader != nil) || job.expectedFlags & Self.exceptionalFlags != 0
            || job.hint != nil || job.expectedIdentity != nil || directoryOpened != nil
        var initial = stat()
        if needIdentity {
            guard fstat(fd, &initial) == 0 else {
                lane.error(errno, job.route.path(from: rootPath))
                direct.incomplete = true; direct.protected = true; direct.uncacheable = true
                if let outline = job.outline { lane.unavailable.insert(outline) }
                return direct.incomplete
            }
            openedIdentity = SweepIdentity(initial)
        }
        let inode = needIdentity ? initial.st_ino : attrs?.inode ?? 0
        let flags = needIdentity ? initial.st_flags : attrs?.flags ?? 0
        if (needIdentity && initial.st_dev != device)
            || (job.expectedInode != 0 && job.expectedInode != inode && job.expectedFlags & Self.namespaceFlags == 0)
            || (job.expectedIdentity.map { expected in openedIdentity.map(expected.sameObject(as:)) != true } ?? false)
            || (job.hint.map { hint in openedIdentity.map(hint.matchesObject) != true } ?? false) {
            lane.error(ESTALE, job.route.path(from: rootPath))
            direct.incomplete = true; direct.protected = true; direct.uncacheable = true
            if let outline = job.outline { lane.unavailable.insert(outline) }
            return direct.incomplete
        }
        if let outline = job.outline, let openedIdentity { lane.identities[outline] = openedIdentity }
        direct.hasSize = true
        if let openedIdentity { direct.usage = openedIdentity.usage }
        let activeBundle = !applications.bundleKeys.isEmpty && applications.bundleKeys.contains(
            SweepFileKey(device: Int64(device), inode: Int64(bitPattern: inode)))
        let restricted = readOnly || job.ancestorBlocked || flags & Self.protectedFlags != 0 || activeBundle
        direct.protected = restricted || (job.outline?.policy.blocked ?? job.ancestorProtected)
        direct.running = activeBundle || job.inheritedRunning
        direct.trashOnly = job.inheritedTrashOnly
        if direct.protected { direct.uncacheable = true; leaves = nil }
        let descendantsBlocked = readOnly || job.ancestorBlocked || activeBundle
            || flags & (Self.protectedFlags & ~UInt32(SF_NOUNLINK)) != 0
        guard job.route.depth < Self.directoryDepth else {
            lane.error(ELOOP, job.route.path(from: rootPath))
            direct.incomplete = true
            direct.uncacheable = true
            return direct.incomplete
        }
        if let directoryOpened { directoryOpened(job.route.path(from: rootPath)) }
        if job.trace?.cache == true, !direct.protected, let reader = indexReader, let openedIdentity {
            let path = job.route.path(from: rootPath)
            if let cached = try? reader(path, fd, openedIdentity, applications, {
                if scheduler.stopped.withLock({ $0 }) { throw CancellationError() }
            }, scheduler.descriptors), stillNames(job, identity: openedIdentity) {
                direct.items = cached.items
                direct.usage = cached.usage
                hit = cached
                leaves = nil
                return direct.incomplete
            }
        }

        var children: [Job] = []
        var order = 0
        var triedReserve = false
        let showChildren = job.outline?.showChildren == true
        let rich = leaves != nil || showChildren
        func record(_ row: Row, _ summary: Summary, identity: SweepIdentity?, kind: SweepNode.Kind,
                    preserveForLinks: Bool = false) -> Outline {
            if let child = childOutline(row, in: job.outline, kind: kind, depth: job.route.depth + 1) {
                let listsOwners = job.outline?.policy.listsOwners == true
                if !preserveForLinks, !listsOwners {
                    // Even with pending folders or hard links, an ordinary leaf below
                    // the top 20 ordinary leaves cannot appear in the final top 20.
                    func before(_ other: (Outline, Summary, SweepIdentity?)) -> Bool {
                        let left = summary.hasSize ? summary.usage.allocated : -1
                        let right = other.1.hasSize ? other.1.usage.allocated : -1
                        return left == right ? child.name < other.0.name : left > right
                    }
                    if let top { lane.addProgress(summary, top: top) }
                    if retained.count == Self.childrenLimit, let last = retained.last {
                        guard before(last) else {
                            omitted.merge(summary)
                            omitted.addEntries(1)
                            return job.bucket
                        }
                        omitted.merge(retained.removeLast().1)
                        omitted.addEntries(1)
                    }
                    var lower = 0
                    var upper = retained.count
                    while lower < upper {
                        let middle = (lower + upper) / 2
                        if before(retained[middle]) { upper = middle } else { lower = middle + 1 }
                    }
                    retained.insert((child, summary, identity), at: lower)
                    return child
                }
                lane.buckets[child] = summary
                if let identity { lane.identities[child] = identity }
                if let top { lane.addProgress(summary, top: top.parent == nil ? child : top) }
                var previewSummary = summary
                if preserveForLinks { previewSummary.incomplete = true }
                unrankedLeaves.append(PartialLeaf(outline: child, summary: previewSummary))
                // A trace needs all immediate contributions for the shard, even when displayed.
                if job.trace?.cache == true { direct.uncacheable = true }
                return child
            }
            direct.merge(summary)
            return job.bucket
        }
        func step(_ row: Row) {
            order += 1
            if row.name[0] == 46, row.length == 1 || (row.length == 2 && row.name[1] == 46) { return }
            let leafRestriction: Bool
            if row.name[0] == 46 && !job.ancestorProtected {
                leafRestriction = SweepClassification.isProtectedName(String(cString: row.name))
            } else { leafRestriction = false }
            if !rich, let size = row.usage {
                direct.items += 1
                direct.usage.add(size)
                direct.hasSize = true
                let active = !applications.nonDirectoryBundleKeys.isEmpty && applications.nonDirectoryBundleKeys.contains(
                    SweepFileKey(device: Int64(device), inode: Int64(bitPattern: row.inode)))
                if leafRestriction || row.flags & Self.protectedFlags != 0 || active {
                    direct.protected = true
                    direct.uncacheable = true
                    direct.running = direct.running || active
                }
                return
            }
            var candidateRoute: Route?
            if row.type == Self.typeDirectory || row.type == 0,
               privacyMayBlockDirectory(named: row.name) {
                let route = Route(parent: job.route,
                                  name: Array(UnsafeBufferPointer(start: row.name, count: row.length + 1)),
                                  order: order)
                let path = route.path(from: rootPath)
                if privacy?.blocks(path) == true {
                    lane.error(EACCES, path)
                    let missing = Summary(items: 1, protected: true, incomplete: true, uncacheable: true)
                    let unavailable = record(row, missing, identity: nil, kind: .folder)
                    if unavailable !== job.bucket { lane.unavailable.insert(unavailable) }
                    direct.incomplete = true
                    direct.uncacheable = true
                    return
                }
                candidateRoute = route
            }
            let identity: SweepIdentity?
            if let known = row.identity {
                identity = known
            } else if row.type == Self.typeDirectory, row.inode != 0 {
                identity = nil
            } else {
                var current = stat()
                guard fstatat(fd, row.name, &current, AT_SYMLINK_NOFOLLOW) == 0 else {
                    let code = errno
                    lane.error(code, job.route.path(from: rootPath) + "/" + String(cString: row.name))
                    let missing = Summary(items: 1, protected: true, incomplete: true, uncacheable: true)
                    _ = record(row, missing, identity: nil, kind: .unavailable)
                    return
                }
                identity = SweepIdentity(current)
            }
            if let identity, identity.device != Int64(device) {
                lane.mounts += 1
                let missing = Summary(items: 1, protected: true, incomplete: true, uncacheable: true)
                _ = record(row, missing, identity: nil, kind: .unavailable)
                return
            }
            if row.type == Self.typeDirectory || identity?.isDirectory == true {
                guard SweepBulkDirectory.isValidName(UnsafeRawBufferPointer(start: row.name, count: row.length)) else {
                    lane.error(EILSEQ, job.route.path(from: rootPath))
                    direct.items += 1; direct.incomplete = true; direct.uncacheable = true
                    return
                }
                if !triedReserve {
                    if scheduler.descriptors.reserve() { owner = Descriptor(fd, budget: scheduler.descriptors) }
                    triedReserve = true
                }
                let outline = childOutline(row, in: job.outline, kind: .folder, depth: job.route.depth + 1)
                let route = candidateRoute ?? Route(
                    parent: job.route,
                    name: Array(UnsafeBufferPointer(start: row.name, count: row.length + 1)),
                    order: order)
                let subtreePolicy = outline?.policy.blocksDescendants ?? (job.ancestorProtected || leafRestriction)
                let childRunning = outline.map { $0.policy.reason == .runningApplication } ?? job.inheritedRunning
                let trashOnly = outline?.policy.trashOnly ?? (leafRestriction ? false : job.inheritedTrashOnly)
                let potentiallyClean = !descendantsBlocked && !subtreePolicy && outline?.policy.blocked != true
                let digest = potentiallyClean && (leaves != nil || outline != nil)
                let cache = collectShards && potentiallyClean && outline?.showChildren != true
                let parentTrace = leaves != nil || job.trace?.cache == true ? job.trace : nil
                let trace = parentTrace != nil || digest || cache
                    ? Trace(parent: parentTrace, route: route, outline: outline, cache: cache) : nil
                children.append(Job(parent: owner, route: route, bucket: outline ?? job.bucket, outline: outline, trace: trace,
                                    expectedInode: identity.map { UInt64(bitPattern: $0.inode) } ?? row.inode,
                                    expectedFlags: identity.map { UInt32($0.flags) } ?? row.flags, expectedIdentity: identity,
                                    hint: row.hint, ancestorBlocked: descendantsBlocked, ancestorProtected: subtreePolicy,
                                    inheritedTrashOnly: trashOnly, inheritedRunning: childRunning, digest: digest))
                lane.enqueuedDirectories += 1
                if job.route.depth == 0 || children.count == 32 {
                    scheduler.offer(&children, localShallow: &localShallow, localDeep: &localDeep,
                                    focusedLocalShallow: &focusedLocalShallow,
                                    focusedLocalDeep: &focusedLocalDeep)
                }
                return
            }
            guard let identity else { return }
            let active = !applications.bundleKeys.isEmpty && applications.bundleKeys.contains(identity.key)
            let policy: SweepPathPolicy? = if showChildren, let outline = job.outline {
                outline.policy.child(String(cString: row.name), parent: outline.path, isDirectory: false, running: applications)
            } else { nil }
            let blocked = descendantsBlocked || identity.isRestricted || active
                || (policy?.blocked ?? (job.ancestorProtected || leafRestriction))
            let multiple = identity.links > 1
            let entry = Summary(items: 1, usage: multiple ? .zero : identity.usage, protected: blocked,
                                running: active || (policy.map { $0.reason == .runningApplication } ?? job.inheritedRunning),
                                trashOnly: policy?.trashOnly ?? (leafRestriction ? false : job.inheritedTrashOnly),
                                uncacheable: multiple || blocked || !identity.isRegular, hasSize: true)
            let bucket = record(row, entry, identity: identity, kind: identity.isLink ? .symbolicLink : .file,
                                preserveForLinks: multiple)
            if multiple {
                do {
                    try lane.link(UInt64(bitPattern: identity.inode), bucket: bucket, directory: job.route,
                                  order: order, usage: identity.usage, limit: hardLinkLimit, checking: {
                        if scheduler.stopped.withLock({ $0 }) { throw CancellationError() }
                    })
                } catch is CancellationError {
                    return
                } catch {
                    lane.linkFailure = true
                    scheduler.stopForAccountingError()
                }
            }
            if !blocked { leaves?.append(row.name, length: row.length, identity: identity) }
        }
        func publishBatch() {
            guard let top else { return }
            let count = lane.pendingItems + direct.items - progressItems
            let first = count >= 128 && scheduler.claimFirstProgress()
            guard count >= 4_096 || first else { return }
            lane.addProgress(Summary(items: direct.items - progressItems,
                                     usage: SweepUsage(allocated: direct.usage.allocated - progressUsage.allocated,
                                                       logical: direct.usage.logical - progressUsage.logical)), top: top)
            progressItems = direct.items
            progressUsage = direct.usage
            addPreview(&lane.pending, finished: false)
            scheduler.publish(&lane.pending, first: first)
            lane.pendingItems = 0
            lane.pendingDirectories = 0
        }
        func failure(_ code: Int32) {
            lane.error(code, job.route.path(from: rootPath))
            direct.incomplete = true
            direct.uncacheable = true
        }

        var useReaddir = bulkDevice == nil
        if let bulkDevice {
            var request = attrlist()
            request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            request.commonattr = Self.required | Self.errorBit | Self.words | Self.inodeBit
            request.fileattr = Self.linkBit | Self.sizes
            if rich {
                request.commonattr |= attrgroup_t(ATTR_CMN_ACCESSMASK | ATTR_CMN_CRTIME | ATTR_CMN_MODTIME | ATTR_CMN_CHGTIME)
                request.dirattr = attrgroup_t(ATTR_DIR_ENTRYCOUNT)
            }
            let exactDevice = rich && geteuid() == 0 ? nil : bulkDevice
            loop: while !scheduler.stopped.withLock({ $0 }) {
                let count = getattrlistbulk(fd, &request, buffer, Self.bufferSize, UInt64(FSOPT_NOFOLLOW))
                if count < 0 {
                    let code = errno
                    if code == EINTR { continue }
                    if order == 0 { useReaddir = true } else { failure(code) }
                    break
                }
                if count == 0 { break }
                var offset = 0
                for index in 0..<Int(count) {
                    if index & 255 == 0, scheduler.stopped.withLock({ $0 }) { break loop }
                    let base = UnsafeRawPointer(buffer).advanced(by: offset)
                    let available = Self.bufferSize - offset
                    let row: Row?
                    if rich {
                        row = (try? SweepBulkDirectory.decodeRow(UnsafeRawBufferPointer(start: base, count: available),
                                                                  hasFollowingRow: index + 1 < count,
                                                                  exactDevice: exactDevice,
                                                                  nativeSizes: true)).map { Row($0, buffer: base) }
                    } else { row = Row(base, available: available, hasNext: index + 1 < count, device: bulkDevice) }
                    guard let row else { failure(EILSEQ); break loop }
                    offset += row.bytes
                    step(row)
                    if order == 128 { publishBatch() }
                }
                scheduler.offer(&children, localShallow: &localShallow, localDeep: &localDeep,
                                focusedLocalShallow: &focusedLocalShallow,
                                focusedLocalDeep: &focusedLocalDeep)
                publishBatch()
            }
        }
        if useReaddir {
            do {
                let listing = try SweepDirectoryListing(borrowing: fd)
                while order & 255 != 0 || !scheduler.stopped.withLock({ $0 }) {
                    do {
                        guard try listing.next({ name, length, _, _ in step(Row(name, Int(length))) }) != nil else { break }
                    } catch SweepFailure.fileSystem(code: EILSEQ) {
                        failure(EILSEQ)
                        direct.items += 1
                    }
                    if order == 128 || order & 4_095 == 0 { publishBatch() }
                }
            } catch SweepFailure.permissionDenied { failure(EACCES) }
            catch SweepFailure.fileSystem(let code) { failure(code) }
            catch { failure(EIO) }
        }
        scheduler.offer(&children, localShallow: &localShallow, localDeep: &localDeep,
                        focusedLocalShallow: &focusedLocalShallow, focusedLocalDeep: &focusedLocalDeep)
        if !scheduler.stopped.withLock({ $0 }) {
            var current = stat()
            if fstat(fd, &current) != 0 { failure(errno) }
            else if let openedIdentity {
                if SweepIdentity(current) != openedIdentity { failure(ESTALE) }
            } else if attrs?.matches(current) != true { failure(ESTALE) }
        }
        return direct.incomplete
    }
}
