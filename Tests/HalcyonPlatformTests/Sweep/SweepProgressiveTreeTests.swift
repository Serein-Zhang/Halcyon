import Foundation
import Testing

@testable import HalcyonPlatform

private final class FrameLog: @unchecked Sendable {
    var frames: [SweepNode] = []
}

private func index(_ node: SweepNode, into nodes: inout [SweepNode.ID: SweepNode]) {
    nodes[node.id] = node
    for child in node.children { index(child, into: &nodes) }
}

/// The browser swaps scan frames for the finished tree by node ID, so a frame must already use
/// the finished tree's IDs, and a branch it calls complete must carry its final figures.
@Test func progressiveFramesUseFinishedIDsAndCompleteBranchesCarryFinalFigures() throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("sweep-progressive-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for branch in 0..<6 {
        var directory = root.appendingPathComponent("branch-\(branch)", isDirectory: true)
        for level in 0..<6 {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for file in 0..<15 {
                try Data(repeating: UInt8(file), count: (branch + 1) * (level + 1) * (file + 1) * 64)
                    .write(to: directory.appendingPathComponent("file-\(file)"))
            }
            directory.appendPathComponent("level-\(level)", isDirectory: true)
        }
    }

    let log = FrameLog()
    let inventory = try SweepScanner(runningBundlePaths: []).scan(.folder(root)) { progress in
        if let partial = progress.partialRoot { log.frames.append(partial) }
    }
    var finished: [SweepNode.ID: SweepNode] = [:]
    index(inventory.root, into: &finished)

    let frames = log.frames
    #expect(!frames.isEmpty)
    for frame in frames {
        #expect(frame.id == inventory.root.id)
        #expect(frame.name == inventory.root.name)
        var shown: [SweepNode.ID: SweepNode] = [:]
        index(frame, into: &shown)
        for (id, node) in shown where node.kind != .aggregate {
            let final = try #require(finished[id], "\(id) is not in the finished tree")
            #expect(node.name == final.name)
            if node.isComplete {
                #expect(node.usage == final.usage, "\(node.name) was complete but changed size")
                #expect(node.itemCount == final.itemCount)
            } else {
                #expect((node.usage?.allocated ?? 0) <= (final.usage?.allocated ?? 0))
            }
        }
    }
}
