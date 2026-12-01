import AppKit
import QuartzCore
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@MainActor
private final class ProbeFeed: ObservableObject {
    @Published var points: [SeriesPoint] = []
    @Published var end = Date()
}

private struct ProbeChart: View {
    @ObservedObject var feed: ProbeFeed
    var body: some View {
        let domain = feed.end.addingTimeInterval(-60)...feed.end
        VStack(spacing: 8) {
            LiveChart(
                title: "probe", series: [.init(id: "p", name: "p", color: .blue, points: feed.points)],
                domain: domain, format: { "\($0)" }, height: 160)
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { _ in
                    Sparkline(points: feed.points, domain: domain, tint: .orange).frame(height: 28)
                }
            }
        }
        .environment(\.surfaceIsActive, true)
        .environment(\.readingInterval, 2)
        .environment(\.chartRendersFinalSample, ProcessInfo.processInfo.environment["HALCYON_CHART_PROBE_STATIC"] == "1")
        .frame(width: 480, height: 280)
    }
}

/// Opt-in real-window measurement: records the composited time axis of every live surface at
/// 60 Hz under `NSApplication.run()` and the process CPU time spent while doing so.
private func windowServerCPU() -> Double {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = ["-axo", "time=,comm="]
    process.standardOutput = pipe
    try? process.run()
    // Drain before waiting: the full process list exceeds the pipe buffer.
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard let line = text.split(separator: "\n").first(where: { $0.hasSuffix("WindowServer") }) else { return .nan }
    let parts = line.split(separator: " ")[0].split(separator: ":").compactMap { Double($0) }
    return parts.reduce(0) { $0 * 60 + $1 }
}

@Suite struct ChartScrollProbe {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_CHART_PROBE"] == "1"))
    @MainActor func probe() throws {
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let feed = ProbeFeed()
        let start = Date()
        feed.points = (0..<20).map {
            SeriesPoint(date: start.addingTimeInterval(Double($0 - 20) * 2), value: Double($0 % 5) * 10 + 20, segment: 0)
        }
        feed.end = feed.points.last!.date
        let host = NSHostingView(rootView: ProbeChart(feed: feed))
        let window = NSWindow(contentRect: CGRect(x: 40, y: 40, width: 480, height: 280),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        window.orderFront(nil)
        func find(_ v: NSView) -> [ChartPlaybackView] {
            (v as? ChartPlaybackView).map { [$0] } ?? v.subviews.flatMap(find)
        }
        var rows = ["wall,surface,display,lastSubmitted"]
        var index = 20
        let measure = Double(ProcessInfo.processInfo.environment["HALCYON_CHART_PROBE_SECONDS"] ?? "12") ?? 12
        var usageStart = rusage()
        var serverStart = 0.0
        let warmup = Timer(timeInterval: 1, repeats: false) { _ in
            MainActor.assumeIsolated {
                getrusage(RUSAGE_SELF, &usageStart)
                serverStart = windowServerCPU()
            }
        }
        let framesDirectory = ProcessInfo.processInfo.environment["HALCYON_CHART_PROBE_FRAMES"]
        var frameIndex = 0
        let frames = Timer(timeInterval: 1.0 / 8, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let framesDirectory, frameIndex < 24,
                      Date().timeIntervalSince(start) > 6,
                      let chart = find(host).first, let layer = chart.layer?.presentation() else { return }
                let scale = 2.0
                let width = Int(chart.bounds.width * scale), height = Int(chart.bounds.height * scale)
                guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.setFillColor(NSColor.white.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: scale, y: -scale)
                layer.render(in: context)
                guard let image = context.makeImage() else { return }
                let rep = NSBitmapImageRep(cgImage: image)
                let name = String(format: "frame-%02d.png", frameIndex)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: framesDirectory).appendingPathComponent(name))
                rows.append("# frame \(name) \(Date().timeIntervalSinceReferenceDate)")
                frameIndex += 1
            }
        }
        let publish = Timer(timeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                feed.points.append(SeriesPoint(date: Date(), value: Double(index % 5) * 10 + 20, segment: 0))
                feed.end = feed.points.last!.date
                index += 1
                rows.append("# sample \(feed.end.timeIntervalSinceReferenceDate)")
            }
        }
        let record = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard ProcessInfo.processInfo.environment["HALCYON_CHART_PROBE_RECORD"] != "0" else { return }
                let t = Date().timeIntervalSinceReferenceDate
                for (i, chart) in find(host).enumerated() {
                    rows.append("\(t),\(i),\(chart.presentationTime() ?? .nan),\(chart.lastSubmittedSample ?? .nan)")
                }
            }
        }
        let stop = Timer(timeInterval: measure + 1, repeats: false) { _ in
            MainActor.assumeIsolated {
                app.stop(nil)
                app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                                 timestamp: 0, windowNumber: 0, context: nil,
                                                 subtype: 0, data1: 0, data2: 0)!, atStart: true)
            }
        }
        for timer in [warmup, publish, record, frames, stop] { RunLoop.main.add(timer, forMode: .common) }
        app.run()
        for timer in [publish, record, frames] { timer.invalidate() }
        var usageEnd = rusage()
        getrusage(RUSAGE_SELF, &usageEnd)
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        let cpu = seconds(usageEnd.ru_utime) + seconds(usageEnd.ru_stime)
            - seconds(usageStart.ru_utime) - seconds(usageStart.ru_stime)
        rows.insert("# cpu \(cpu) windowserver \(windowServerCPU() - serverStart) over \(measure)", at: 0)
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HALCYON_CHART_PROBE_OUT"] ?? "/tmp/chart-probe.csv")
        try rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
