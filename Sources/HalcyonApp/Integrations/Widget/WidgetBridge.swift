import Foundation

/// The small, versioned payload is shared by the app and its separately built WidgetKit extension.
struct WidgetSnapshot: Codable, Sendable {
    struct Fan: Codable, Sendable {
        let id: Int
        let rpm: Double?
    }
    struct TemperaturePoint: Codable, Sendable {
        let date: Date
        let celsius: Double?
    }
    enum FanState: String, Codable, Sendable {
        case available, fanless, unavailable, unsupported
    }

    let sampledAt: Date
    let temperature: Double?
    let fans: [Fan]
    let fanState: FanState
    let mode: String
    let systemWatts: Double?
    let temperatureHistory: [TemperaturePoint]
}

enum WidgetSharedStorage {
    static let groupInfoKey = "HalcyonAppGroupIdentifier"
    private static let filename = "widget-snapshot-v1.json"

    static func fileURL(bundle: Bundle = .main) -> URL? {
        guard let group = bundle.object(forInfoDictionaryKey: groupInfoKey) as? String,
            !group.isEmpty,
            let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return container.appendingPathComponent(filename, isDirectory: false)
    }

    static func load(bundle: Bundle = .main) -> WidgetSnapshot? {
        guard let url = fileURL(bundle: bundle), let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}

#if !HALCYON_WIDGET
import HalcyonCore
import HalcyonPlatform
import OSLog
import WidgetKit

/// Owned by AppDelegate. Publish once after each hardware sample and status refresh.
@MainActor
final class WidgetBridge {
    private let logger = Logger(subsystem: "com.serein.halcyon", category: "widget")
    private var history: [WidgetSnapshot.TemperaturePoint] = []
    private var lastReload: Date?
    private var reportedStorageFailure = false
    private let reloadInterval: TimeInterval = 60
    private let historyLimit = 60

    func publish(snapshot: HardwareSnapshot, status: ControlStatus,
                 presets: [FixedRPMPreset], curves: [FanCurve]) {
        let temperature = (snapshot.temperature?.celsius).flatMapFinite
        history.append(.init(date: snapshot.sampledAt, celsius: temperature))
        if history.count > historyLimit { history.removeFirst(history.count - historyLimit) }

        let fans: [WidgetSnapshot.Fan]
        let fanState: WidgetSnapshot.FanState
        switch snapshot.fans {
        case .available(let readings):
            fans = readings.map { .init(id: $0.id, rpm: $0.rpm.flatMapFinite) }
            fanState = .available
        case .fanless:
            fans = []
            fanState = .fanless
        case .unavailable, .notSampled:
            fans = []
            fanState = .unavailable
        case .unsupported:
            fans = []
            fanState = .unsupported
        }
        let summary = WidgetSnapshot(
            sampledAt: snapshot.sampledAt, temperature: temperature, fans: fans,
            fanState: fanState, mode: status.title(presets: presets, curves: curves),
            systemWatts: snapshot.power.systemWatts.flatMapFinite, temperatureHistory: history)
        guard let url = WidgetSharedStorage.fileURL() else {
            if !reportedStorageFailure {
                logger.warning("Widget app group is not configured or is inaccessible")
                reportedStorageFailure = true
            }
            return
        }
        do {
            try JSONEncoder().encode(summary).write(to: url, options: .atomic)
            reportedStorageFailure = false
        } catch {
            if !reportedStorageFailure {
                logger.error("Cannot write widget snapshot: \(error.localizedDescription, privacy: .public)")
                reportedStorageFailure = true
            }
            return
        }
        let now = Date()
        let needsReload = lastReload.map { now.timeIntervalSince($0) >= reloadInterval || now < $0 } ?? true
        if needsReload {
            WidgetCenter.shared.reloadAllTimelines()
            lastReload = now
        }
    }
}

private extension Optional where Wrapped == Double {
    var flatMapFinite: Double? {
        guard let value = self, value.isFinite else { return nil }
        return value
    }
}
#endif
