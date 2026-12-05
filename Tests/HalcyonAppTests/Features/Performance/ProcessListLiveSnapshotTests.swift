import AppKit
import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonUI

/// Captures the live process panel from the same ProcessListModel and ProcessSampler used by the
/// app. `ProcessListView` owns its model privately, so this harness renders its real
/// `ProcessListPanelContent` with observed rows instead of guessing whether that view's `.task`
/// has left its loading state. This is a test harness, not a launched Halcyon app.
///
/// Opt in with `HALCYON_PROCESS_SNAPSHOT_DIR=/path/to/output swift test --filter ProcessListLiveSnapshots`.
/// The four files contain real process names, PIDs, and sampled readings from the test machine.
@Suite(.serialized)
struct ProcessListLiveSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_PROCESS_SNAPSHOT_DIR"]?.isEmpty == false))
    @MainActor
    func renderLiveProcessListSnapshots() async throws {
        let directory = URL(
            fileURLWithPath: try #require(
                ProcessInfo.processInfo.environment["HALCYON_PROCESS_SNAPSHOT_DIR"]),
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared

        let model = ProcessListModel()
        let observer = Task { await model.observe(whileActive: true) }
        do {
            try await Self.waitForRealRows(in: model)
            let rows = model.rows
            #expect(!rows.isEmpty, "The live process sampler returned no rows.")

            for language in [SnapshotLanguage.chinese, .english] {
                try await language.rendering {
                    for appearance in Self.appearances {
                        let filename = "processes-\(language.rawValue)-\(appearance.name).png"
                        try await Self.render(
                            rows: rows,
                            model: model,
                            appearance: appearance,
                            to: directory.appendingPathComponent(filename))
                    }
                }
            }
        } catch {
            observer.cancel()
            await observer.value
            throw error
        }
        observer.cancel()
        await observer.value
    }

    private static let appearances: [(name: String, native: NSAppearance.Name, scheme: ColorScheme)] = [
        ("light", .aqua, .light),
        ("dark", .darkAqua, .dark),
    ]

    @MainActor
    private static func waitForRealRows(in model: ProcessListModel) async throws {
        let readyDeadline = ContinuousClock.now.advanced(by: .seconds(15))
        while model.status == .loading || model.rows.isEmpty {
            if model.status == .unavailable {
                throw ProcessListSnapshotError.samplerUnavailable
            }
            guard ContinuousClock.now < readyDeadline else {
                throw ProcessListSnapshotError.samplingTimedOut
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        // The first sample establishes the CPU baseline. Give the real sampler one interval to
        // produce CPU deltas where macOS exposes them; rows remain genuine if a reading is absent.
        let cpuDeadline = ContinuousClock.now.advanced(by: .seconds(5))
        while model.status == .ready,
            !model.rows.contains(where: { $0.sample.cpuPercent != nil }),
            ContinuousClock.now < cpuDeadline
        {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard model.status == .ready, !model.rows.isEmpty else {
            throw ProcessListSnapshotError.samplerUnavailable
        }
    }

    @MainActor
    private static func render(
        rows: [ProcessListRow],
        model: ProcessListModel,
        appearance: (name: String, native: NSAppearance.Name, scheme: ColorScheme),
        to url: URL
    ) async throws {
        let size = NSSize(width: 1180, height: 760)
        let rootView = ProcessListSnapshotPanel(rows: rows, model: model)
            .font(DesignTokens.TypeSize.bodyFont)
            .environment(\.surfaceIsActive, true)
            .environment(\.colorScheme, appearance.scheme)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(DesignTokens.Colors.canvas)
            .transaction { $0.animation = nil }
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.wantsLayer = true
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(
                x: -size.width - 200, y: -size.height - 200,
                width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance.native)
        window.contentView = hosting
        window.setContentSize(size)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            window.close()
        }

        hosting.layoutSubtreeIfNeeded()
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(100))
            hosting.layoutSubtreeIfNeeded()
        }

        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2),
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url, options: .atomic)
    }
}

@MainActor
private struct ProcessListSnapshotPanel: View {
    let rows: [ProcessListRow]
    let model: ProcessListModel
    @State private var query = ""
    @State private var sorting = ProcessListSort.initial

    var body: some View {
        ProcessListPanelContent(
            rows: rows,
            status: .ready,
            query: $query,
            sorting: $sorting,
            icon: { model.icon(for: $0) },
            canPerformActions: { model.canPerformActions(for: $0) },
            reveal: { _ in },
            viewInActivityMonitor: { _ in },
            prepareQuit: { _ in },
            feedbackMessage: nil,
            feedbackSymbol: "info.circle",
            feedbackIsProblem: false,
            clearFeedback: {})
    }
}

private enum ProcessListSnapshotError: Error, CustomStringConvertible {
    case samplerUnavailable
    case samplingTimedOut

    var description: String {
        switch self {
        case .samplerUnavailable:
            "The live ProcessListModel did not produce a ready process snapshot."
        case .samplingTimedOut:
            "The live ProcessListModel did not leave loading state within 15 seconds."
        }
    }
}
