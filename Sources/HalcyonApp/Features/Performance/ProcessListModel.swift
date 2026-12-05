import AppKit
import Darwin
import Foundation
import HalcyonPlatform
import SwiftUI

enum ProcessListStatus: Equatable {
    case loading, ready, unavailable
}

@MainActor
final class ProcessListModel: ObservableObject {
    @Published private(set) var rows: [ProcessListRow] = []
    @Published private(set) var status: ProcessListStatus = .loading

    private static let firstUserUID: UInt32 = 500
    private static let launchDateTolerance: TimeInterval = 1

    private struct ApplicationMetadata {
        let name: String?
        let bundleIdentifier: String?
        let bundlePath: String?
        let isOrdinary: Bool
    }

    private enum CachedApplicationIcon {
        case available(NSImage)
        case unavailable
    }

    private var activeSession: UUID?
    private var metadataByIdentity: [ProcessIdentity: ApplicationMetadata] = [:]
    private var applicationsByIdentity: [ProcessIdentity: NSRunningApplication] = [:]
    private var iconsByIdentity: [ProcessIdentity: CachedApplicationIcon] = [:]
    private let currentUID: UInt32

    init() {
        currentUID = UInt32(getuid())
    }

    func observe(whileActive active: Bool) async {
        guard active else {
            endVisibleSession()
            return
        }

        let session = UUID()
        let sampler = ProcessSampler()
        activeSession = session
        rows = []
        if status != .loading { status = .loading }
        clearApplicationCache()

        defer {
            if activeSession == session {
                activeSession = nil
                if !rows.isEmpty { rows = [] }
                if status != .loading { status = .loading }
                clearApplicationCache()
            }
        }

        while !Task.isCancelled {
            guard activeSession == session else { return }

            let samples = await sampler.sample()
            guard !Task.isCancelled, activeSession == session else { return }

            if let samples {
                rows = makeRows(from: samples)
                if status != .ready { status = .ready }
            } else {
                if !rows.isEmpty { rows = [] }
                if status != .unavailable { status = .unavailable }
                clearApplicationCache()
            }

            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
        }
    }

    func icon(for row: ProcessListRow) -> NSImage? {
        guard row.kind == .application,
              let identity = row.sample.identity,
              metadataByIdentity[identity]?.isOrdinary == true,
              let application = applicationsByIdentity[identity]
        else { return nil }

        if let cached = iconsByIdentity[identity] {
            switch cached {
            case .available(let image): return image
            case .unavailable: return nil
            }
        }
        if let image = application.icon {
            iconsByIdentity[identity] = .available(image)
            return image
        }
        iconsByIdentity[identity] = .unavailable
        return nil
    }

    func canPerformActions(for row: ProcessListRow) -> Bool {
        guard row.kind == .application,
              row.sample.availability == .readable,
              row.sample.ownerUID == currentUID,
              row.sample.pid != getpid(),
              let identity = row.sample.identity,
              let metadata = metadataByIdentity[identity],
              metadata.isOrdinary,
              let bundlePath = metadata.bundlePath,
              !Self.isSystemBundlePath(bundlePath),
              let bundleIdentifier = metadata.bundleIdentifier,
              !bundleIdentifier.isEmpty,
              bundleIdentifier != "com.apple.finder",
              URL(fileURLWithPath: bundlePath).lastPathComponent != "Finder.app",
              applicationsByIdentity[identity] != nil
        else { return false }
        return true
    }

    private func endVisibleSession() {
        activeSession = nil
        if !rows.isEmpty { rows = [] }
        if status != .loading { status = .loading }
        clearApplicationCache()
    }

    private func clearApplicationCache() {
        metadataByIdentity.removeAll(keepingCapacity: false)
        applicationsByIdentity.removeAll(keepingCapacity: false)
        iconsByIdentity.removeAll(keepingCapacity: false)
    }

    private func makeRows(from samples: [ProcessSample]) -> [ProcessListRow] {
        var samplesByPID: [Int32: ProcessSample] = [:]
        samplesByPID.reserveCapacity(samples.count)
        for sample in samples {
            samplesByPID[sample.pid] = sample
        }

        var runningApplicationPIDs = Set<Int32>()
        var matchedMetadataByPID: [Int32: ApplicationMetadata] = [:]
        var nextMetadataByIdentity: [ProcessIdentity: ApplicationMetadata] = [:]
        var nextApplicationsByIdentity: [ProcessIdentity: NSRunningApplication] = [:]

        for application in NSWorkspace.shared.runningApplications where !application.isTerminated {
            let pid = application.processIdentifier
            runningApplicationPIDs.insert(pid)

            guard let sample = samplesByPID[pid],
                  sample.availability == .readable,
                  let identity = sample.identity,
                  let launchDate = application.launchDate,
                  Self.launchDate(launchDate, matches: identity)
            else { continue }

            let metadata = metadataByIdentity[identity] ?? Self.metadata(for: application)
            matchedMetadataByPID[pid] = metadata
            nextMetadataByIdentity[identity] = metadata
            nextApplicationsByIdentity[identity] = application
        }

        metadataByIdentity = nextMetadataByIdentity
        applicationsByIdentity = nextApplicationsByIdentity
        iconsByIdentity = iconsByIdentity.filter { nextMetadataByIdentity[$0.key] != nil }

        return samples.map { sample in
            let metadata = matchedMetadataByPID[sample.pid]
            let kind = Self.kind(
                for: sample,
                metadata: metadata,
                hasUnverifiedApplication: runningApplicationPIDs.contains(sample.pid) && metadata == nil,
                currentUID: currentUID
            )
            let name = metadata?.name.flatMap { $0.isEmpty ? nil : $0 }
                ?? sample.name.flatMap { $0.isEmpty ? nil : $0 }
                ?? String(sample.pid)
            return ProcessListRow(sample: sample, name: name, kind: kind)
        }
    }

    private static func metadata(for application: NSRunningApplication) -> ApplicationMetadata {
        let bundleURL = application.bundleURL?.standardizedFileURL.resolvingSymlinksInPath()
        return ApplicationMetadata(
            name: application.localizedName,
            bundleIdentifier: application.bundleIdentifier,
            bundlePath: bundleURL?.path,
            isOrdinary: application.activationPolicy == .regular
                && bundleURL?.pathExtension == "app"
        )
    }

    private static func kind(
        for sample: ProcessSample,
        metadata: ApplicationMetadata?,
        hasUnverifiedApplication: Bool,
        currentUID: UInt32
    ) -> ProcessListKind {
        guard let ownerUID = sample.ownerUID else { return .unknown }

        if ownerUID != currentUID {
            return ownerUID < firstUserUID ? .system : .otherUser
        }

        guard sample.availability == .readable,
              sample.identity != nil
        else { return .unknown }

        if hasUnverifiedApplication { return .unknown }
        return metadata?.isOrdinary == true ? .application : .background
    }

    private static func launchDate(_ date: Date, matches identity: ProcessIdentity) -> Bool {
        let launchTime = date.timeIntervalSince1970
        let processStart = TimeInterval(identity.startSeconds)
            + TimeInterval(identity.startMicroseconds) / 1_000_000
        return launchTime.isFinite && processStart.isFinite
            && abs(launchTime - processStart) <= launchDateTolerance
    }

    private static func isSystemBundlePath(_ path: String) -> Bool {
        path == "/System" || path.hasPrefix("/System/")
    }
}
