import CryptoKit
import Foundation
import Darwin

extension SweepScanKernel {
    private struct Branch {
        var summary = Summary()
        var children: [SweepTreeDigest.Child] = []
        var missingHash = false
        var directoryNames: [String] = []
        var proof: SweepReuseProof?
    }

    private struct Credential {
        let digest: SHA256Digest?
        let proof: SweepReuseProof?
    }

    func reduce(_ measured: consuming [Lane], root: Outline, index: SweepIndexSession?,
                timing: ((String) -> Void)?, checking: () throws -> Void) throws -> Result {
        var lanes = measured
        var buckets: [Outline: Summary] = [:]
        var identities: [Outline: SweepIdentity] = [:]
        var omitted: [Outline: Summary] = [:]
        var unavailable: Set<Outline> = []
        var links: [UInt64: Link] = [:]
        let spill = try lanes.contains(where: { $0.spilledLinks != nil }) ? SweepHardLinkSpill() : nil
        var traces = [[Traced]](repeating: [], count: Self.directoryDepth + 1)
        var indexed: [Trace: Indexed] = [:]
        var coverage = (denied: 0, unreadable: 0, mounts: 0, examples: [URL]())
        var enqueued = 1 // The scope directory is seeded before a lane begins.
        var processed = 0
        var abandoned = 0
        while let lane = lanes.popLast() {
            try checking()
            guard !lane.linkFailure else { throw SweepFailure.fileSystem(code: EIO) }
            if let other = lane.spilledLinks { try spill?.merge(other, checking: checking) }
            for (outline, summary) in lane.buckets { buckets[outline, default: .init()].merge(summary) }
            identities.merge(lane.identities) { first, _ in first }
            omitted.merge(lane.omitted) { first, _ in first }
            unavailable.formUnion(lane.unavailable)
            for (offset, link) in lane.links.enumerated() {
                if offset & 255 == 0 { try checking() }
                let (inode, candidate) = link
                if let spill { try spill.record(inode, candidate); continue }
                if let previous = links[inode],
                   !Route.precedes(candidate.directory, candidate.order, previous.directory, previous.order) { continue }
                links[inode] = candidate
            }
            for item in lane.traced { traces[item.trace.depth].append(item) }
            for item in lane.indexed { indexed[item.trace] = item }
            coverage.denied += lane.denied
            coverage.unreadable += lane.unreadable
            coverage.mounts += lane.mounts
            enqueued += lane.enqueuedDirectories
            processed += lane.processedDirectories
            abandoned += lane.abandonedDirectories
            coverage.examples.append(contentsOf: lane.examples.prefix(64 - coverage.examples.count))
        }
        timing?("kernel_merge_lanes")
        guard enqueued == processed + abandoned,
              abandoned <= coverage.denied + coverage.unreadable + coverage.mounts else {
            throw SweepFailure.fileSystem(code: EIO)
        }
        if let spill {
            try spill.visit(checking: checking) { _, bucket, _, usage in
                buckets[bucket, default: .init()].usage.add(usage)
            }
        } else {
            for (index, link) in links.values.enumerated() {
                if index & 255 == 0 { try checking() }
                buckets[link.bucket, default: .init()].usage.add(link.usage)
            }
        }
        links.removeAll(keepingCapacity: false)
        timing?("kernel_apply_links")

        // Only hashed candidate subtrees and the directory index retain post-order data.
        // Workers never wait for child summaries; this pass does not touch the filesystem.
        var branches: [Trace: Branch] = [:]
        var credentials: [Outline: Credential] = [:]
        for depth in traces.indices.reversed() {
            for (offset, item) in traces[depth].enumerated() {
                if offset & 127 == 0 { try checking() }
                let trace = item.trace
                var branch = branches.removeValue(forKey: trace) ?? Branch()
                let shard = indexed.removeValue(forKey: trace)
                if let shard { branch.summary.merge(shard.direct) }
                if let hit = shard?.hit {
                    index?.accept(hit)
                    branch.proof = hit.proof
                }
                let usable = !branch.summary.incomplete && !branch.summary.protected
                if !usable { branch.summary.uncacheable = true }
                let digest: SHA256Digest?
                if usable, !branch.missingHash, branch.proof == nil, let local = item.directHash {
                    digest = try SweepTreeDigest.directory(local, children: &branch.children, checking: checking)
                } else { digest = nil }
                if let outline = trace.outline, digest != nil || branch.proof != nil {
                    credentials[outline] = Credential(digest: digest, proof: branch.proof)
                }
                var recorded = shard?.hit != nil
                if !recorded, trace.cache, usable, !branch.summary.uncacheable, let index, let shard {
                    let path = shard.route.path(from: rootPath)
                    if branch.directoryNames.count <= 256,
                       branch.directoryNames.reduce(0, { $0 + $1.utf8.count }) <= 32 * 1_024 {
                        recorded = index.recordSubtree(path: path, usage: branch.summary.usage,
                                                      items: branch.summary.items, directories: branch.directoryNames)
                    }
                }
                if let parent = trace.parent {
                    if parent.cache { branches[parent, default: Branch()].summary.merge(branch.summary) }
                    if let proof = branch.proof { branches[parent, default: Branch()].proof = proof }
                    if let digest, let metadata = item.metadata {
                        branches[parent, default: Branch()].children.append(
                            SweepTreeDigest.Child(name: trace.name, metadata: metadata, digest: digest))
                    } else {
                        branches[parent, default: Branch()].missingHash = true
                    }
                    if parent.cache {
                        if recorded, branches[parent, default: Branch()].directoryNames.count <= 256 {
                            let name = trace.name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
                            branches[parent, default: Branch()].directoryNames.append(name)
                        } else {
                            branches[parent, default: Branch()].summary.uncacheable = true
                        }
                    }
                }
            }
            traces[depth].removeAll(keepingCapacity: false)
        }
        timing?("kernel_credentials")

        var grouped: [Outline: [Outline]] = [:]
        for node in buckets.keys {
            if let parent = node.parent { grouped[parent, default: []].append(node) }
        }
        func materialize(_ node: Outline, ancestorDetached: Bool = false) throws -> Entry {
            try checking()
            let summary = buckets[node, default: .init()]
            let identity = identities[node]
            let credential = credentials[node]
            var detached = ancestorDetached
            var changed = ancestorDetached
            if !detached, let identity, identity.isDirectory {
                // Parent workers publish without waiting. Ensure that a displayed
                // branch still names the verified object after all its jobs finish.
                let scope = node === root
                let prefix = root.path.utf8.count + (root.path == "/" ? 0 : 1)
                let fd = scope ? open(physicalRootPath ?? rootPath, sweepAbsoluteDirectoryFlags)
                    : openat(rootFD, String(decoding: node.path.utf8.dropFirst(prefix), as: UTF8.self),
                             sweepAbsoluteDirectoryFlags)
                if fd >= 0 {
                    let current = try? SweepIdentity.read(fd)
                    detached = current.map { !identity.sameObject(as: $0) } != false
                        || (try? SweepTraversalVolume.read(fd)).map(SweepTraversalVolume.init) != volume
                    changed = detached || current != identity
                    _ = close(fd)
                } else { detached = true; changed = true }
                if changed, !summary.incomplete {
                    coverage.unreadable += 1
                    if coverage.examples.count < 64 { coverage.examples.append(URL(fileURLWithPath: node.path)) }
                }
            }
            var entry = Entry(name: node.name, kind: unavailable.contains(node) ? .unavailable : node.kind,
                              identity: identity, usage: summary.hasSize ? summary.usage : nil,
                              complete: !summary.incomplete && !changed, protected: summary.protected || changed,
                              reason: summary.running ? .runningApplication : nil, trashOnly: summary.trashOnly,
                              listsOwners: node.showChildren && node.policy.listsOwners, items: summary.items,
                              digest: credential?.digest, reuseProof: credential?.proof, cacheable: false)
            if let dropped = omitted[node] {
                entry.includeUsage(dropped.hasSize ? dropped.usage : nil, items: dropped.items,
                                   complete: !dropped.incomplete, protected: dropped.protected,
                                   reason: dropped.running ? .runningApplication : nil, trashOnly: dropped.trashOnly)
                entry.otherUsage = dropped.usage
                entry.otherItems = dropped.items
                entry.otherEntries = dropped.entries
                entry.otherIncomplete = dropped.incomplete || detached
                entry.otherHasSize = dropped.hasSize
            }
            for child in grouped[node] ?? [] {
                entry.include(try materialize(child, ancestorDetached: detached), visible: true)
            }
            if entry.listsOwners { entry.children.sort(by: Entry.larger) }
            if entry.complete, !entry.protected, entry.digest != nil { entry.digestVersion = .directoryV1 }
            return entry
        }
        let result = try materialize(root)
        timing?("kernel_materialize")
        return Result(root: result, coverage: SweepScanCoverage(
            permissionDenied: coverage.denied, otherUnreadable: coverage.unreadable,
            skippedMounts: coverage.mounts, unreadableExamples: coverage.examples))
    }
}
