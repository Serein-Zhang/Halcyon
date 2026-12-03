import Foundation

/// The small payload shared by the app and its separately built WidgetKit extension
/// (Scripts/build/build-widget.sh compiles this file with `-D HALCYON_WIDGET`).
///
/// The file name stays `widget-snapshot-v1.json`: every field added after v1 is optional and the
/// decoder tolerates missing or unrecognised values, so a newer widget still reads a file written by
/// an older app, and an older widget ignores the extra keys.
struct WidgetSnapshot: Codable, Sendable, Equatable {
    struct Fan: Codable, Sendable, Equatable {
        let id: Int
        let rpm: Double?
    }
    struct TemperaturePoint: Codable, Sendable, Equatable {
        let date: Date
        let celsius: Double?
    }
    enum FanState: String, Codable, Sendable {
        case available, fanless, unavailable, unsupported
    }
    /// Mirrors `StatusLevel` (清晏／微澜／风起).
    enum StatusLevel: String, Codable, Sendable {
        case clear, attention, elevated, critical
    }
    /// Mirrors `ThermalPressure`: the macOS thermal state, never a temperature.
    enum Pressure: String, Codable, Sendable {
        case nominal, fair, serious, critical, unknown
    }
    enum TemperatureUnit: String, Codable, Sendable {
        case celsius, fahrenheit
    }

    var sampledAt: Date
    var temperature: Double?
    var fans: [Fan]
    var fanState: FanState
    /// The fan-control mode title, already localised by the app.
    var mode: String?
    var systemWatts: Double?
    /// One point per minute, oldest first; the last point is the current, still open minute.
    var temperatureHistory: [TemperaturePoint]
    // Added in beta0.3.
    var statusLevel: StatusLevel? = nil
    /// The status reason, already localised by the app.
    var statusReason: String? = nil
    var pressure: Pressure? = nil
    var temperatureUnit: TemperatureUnit? = nil
    /// The display source title, already localised by the app.
    var temperatureSourceTitle: String? = nil
    /// Set when the app quits; the readings are then no longer current.
    var stoppedAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case sampledAt, temperature, fans, fanState, mode, systemWatts, temperatureHistory
        case statusLevel, statusReason, pressure, temperatureUnit, temperatureSourceTitle, stoppedAt
    }

    /// Readings older than this are shown as「—」with their sample time.
    static let staleInterval: TimeInterval = 180
}

extension WidgetSnapshot {
    /// Only `sampledAt` is required. A missing, malformed or unrecognised optional value degrades to
    /// "unknown" instead of discarding the whole snapshot.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sampledAt = try container.decode(Date.self, forKey: .sampledAt)
        func optional<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? container.decodeIfPresent(type, forKey: key)) ?? nil
        }
        func finite(_ key: CodingKeys) -> Double? {
            optional(Double.self, key).flatMap { $0.isFinite ? $0 : nil }
        }
        temperature = finite(.temperature)
        fans = optional([Fan].self, .fans) ?? []
        fanState = optional(String.self, .fanState).flatMap(FanState.init(rawValue:)) ?? .unavailable
        mode = optional(String.self, .mode).flatMap { $0.isEmpty ? nil : $0 }
        systemWatts = finite(.systemWatts)
        temperatureHistory = optional([TemperaturePoint].self, .temperatureHistory) ?? []
        statusLevel = optional(String.self, .statusLevel).flatMap(StatusLevel.init(rawValue:))
        statusReason = optional(String.self, .statusReason).flatMap { $0.isEmpty ? nil : $0 }
        pressure = optional(String.self, .pressure).flatMap(Pressure.init(rawValue:))
        temperatureUnit = optional(String.self, .temperatureUnit).flatMap(TemperatureUnit.init(rawValue:))
        temperatureSourceTitle = optional(String.self, .temperatureSourceTitle).flatMap { $0.isEmpty ? nil : $0 }
        stoppedAt = optional(Date.self, .stoppedAt)
    }
}

/// What the widget may claim about the data it holds.
enum WidgetFreshness: Equatable, Sendable {
    /// No snapshot: the app has not run since installation, or the app group is unavailable.
    case waiting
    case live
    /// The app stopped updating without quitting (crash, force quit, stalled sampling).
    case stale(lastSample: Date)
    /// The app quit normally.
    case stopped(at: Date)

    init(_ snapshot: WidgetSnapshot?, at now: Date) {
        guard let snapshot else { self = .waiting; return }
        if let stoppedAt = snapshot.stoppedAt {
            self = .stopped(at: stoppedAt)
        } else if now.timeIntervalSince(snapshot.sampledAt) >= WidgetSnapshot.staleInterval {
            self = .stale(lastSample: snapshot.sampledAt)
        } else {
            self = .live
        }
    }
}

/// Fan speed as the widget may present it: measured RPM only, never a target or a zero stand-in.
enum WidgetFanReading: Equatable, Sendable {
    case fanless
    case unknown
    /// Sorted by fan id; nil for a fan whose speed could not be read.
    case speeds([Double?])

    init(_ snapshot: WidgetSnapshot) {
        switch snapshot.fanState {
        case .fanless:
            self = .fanless
        case .available:
            let speeds = snapshot.fans.sorted { $0.id < $1.id }.map { $0.rpm.flatMap { $0.isFinite ? $0 : nil } }
            self = speeds.contains { $0 != nil } ? .speeds(speeds) : .unknown
        case .unavailable, .unsupported:
            self = .unknown
        }
    }
}

/// Values the widget renders. Every reading is nil unless the snapshot is live, so stale data never
/// appears as a current value.
struct WidgetReadings: Equatable, Sendable {
    let freshness: WidgetFreshness
    let statusLevel: WidgetSnapshot.StatusLevel?
    let statusReason: String?
    let mode: String?
    let temperature: Double?
    let temperatureSourceTitle: String?
    let unit: WidgetSnapshot.TemperatureUnit
    let fans: WidgetFanReading
    let pressure: WidgetSnapshot.Pressure?
    let systemWatts: Double?
    let history: [WidgetSnapshot.TemperaturePoint]
    /// The time shown in the footer: last sample, or when the app quit.
    let updatedAt: Date?

    init(_ snapshot: WidgetSnapshot?, at now: Date) {
        freshness = WidgetFreshness(snapshot, at: now)
        unit = snapshot?.temperatureUnit ?? .celsius
        switch freshness {
        case .stopped(let date): updatedAt = date
        default: updatedAt = snapshot?.sampledAt
        }
        guard freshness == .live, let snapshot else {
            statusLevel = nil
            statusReason = nil
            mode = nil
            temperature = nil
            temperatureSourceTitle = nil
            fans = .unknown
            pressure = nil
            systemWatts = nil
            history = []
            return
        }
        statusLevel = snapshot.statusLevel
        statusReason = snapshot.statusLevel == nil ? nil : snapshot.statusReason
        mode = snapshot.mode
        temperature = snapshot.temperature
        temperatureSourceTitle = snapshot.temperatureSourceTitle
        fans = WidgetFanReading(snapshot)
        pressure = snapshot.pressure
        systemWatts = snapshot.systemWatts
        history = snapshot.temperatureHistory
    }
}

/// Number formatting shared by the widget and its tests. nil means "show —".
enum WidgetFormat {
    static func temperature(
        _ celsius: Double?, unit: WidgetSnapshot.TemperatureUnit, locale: Locale = .current
    ) -> String? {
        guard let celsius, celsius.isFinite else { return nil }
        let value = unit == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return value.formatted(.number.precision(.fractionLength(0)).locale(locale))
    }

    static func unitSymbol(_ unit: WidgetSnapshot.TemperatureUnit) -> String {
        unit == .fahrenheit ? "°F" : "°C"
    }

    static func rpm(_ rpm: Double?, locale: Locale = .current) -> String? {
        guard let rpm, rpm.isFinite, rpm >= 0 else { return nil }
        return rpm.formatted(.number.precision(.fractionLength(0)).locale(locale))
    }

    static func watts(_ watts: Double?, locale: Locale = .current) -> String? {
        guard let watts, watts.isFinite else { return nil }
        return watts.formatted(.number.precision(.fractionLength(1)).locale(locale))
    }
}

/// `halcyon://page/<SidebarPage.rawValue>`: the only URL form the app accepts from the widget.
enum WidgetLink {
    static let scheme = "halcyon"
    static let host = "page"

    static func url(page: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = "/" + page
        return components.url!
    }

    /// The page name of a well-formed link, or nil for anything else (other scheme or host, extra
    /// path segments, query, fragment, credentials or port).
    static func pageName(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == scheme,
            components.host?.lowercased() == host,
            components.user == nil, components.password == nil, components.port == nil,
            components.query == nil, components.fragment == nil
        else { return nil }
        let segments = components.path.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.count == 2, segments[0].isEmpty, !segments[1].isEmpty else { return nil }
        return String(segments[1])
    }
}

enum WidgetSharedStorage {
    static let groupInfoKey = "HalcyonAppGroupIdentifier"
    static let filename = "widget-snapshot-v1.json"
    static let widgetKind = "HalcyonOverview"

    static func fileURL(bundle: Bundle = .main) -> URL? {
        guard let group = bundle.object(forInfoDictionaryKey: groupInfoKey) as? String,
            !group.isEmpty,
            let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return container.appendingPathComponent(filename, isDirectory: false)
    }

    static func load(bundle: Bundle = .main) -> WidgetSnapshot? {
        guard let url = fileURL(bundle: bundle) else { return nil }
        return load(from: url)
    }

    static func load(from url: URL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}

#if !HALCYON_WIDGET
import AppKit
import HalcyonCore
import HalcyonPlatform
import OSLog
import WidgetKit

/// Owned by AppDelegate and fed once per hardware sample. It never asks for extra sampling: it folds
/// each sample into a per-minute temperature history and writes the shared file at most once a minute,
/// sooner only when the selected temperature source, status word, fan mode, fan state or thermal pressure
/// changes. Reloads are scoped to this widget; on quit it marks the file as stopped.
@MainActor
final class WidgetBridge: NSObject {
    static let writeInterval: TimeInterval = 60
    static let changeWriteInterval: TimeInterval = 5
    static let historyMinutes = 60

    private struct Bucket {
        let index: Int
        var sum = 0.0
        var count = 0
        var lastDate: Date
    }

    private let logger = Logger(subsystem: "com.serein.halcyon", category: "widget")
    private let storageURL: URL?
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let reloadTimelines: @MainActor () -> Void
    private var closedHistory: [WidgetSnapshot.TemperaturePoint] = []
    private var bucket: Bucket?
    private var latest: WidgetSnapshot?
    private var lastAttempted: WidgetSnapshot?
    private var lastPersisted: WidgetSnapshot?
    private var lastWriteAttempt: Date?
    private var reportedStorageFailure = false

    init(
        storageURL: URL? = WidgetSharedStorage.fileURL(), defaults: UserDefaults = .standard,
        reloadTimelines: @escaping @MainActor () -> Void = {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedStorage.widgetKind)
        }
    ) {
        self.storageURL = storageURL
        self.defaults = defaults
        self.reloadTimelines = reloadTimelines
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(applicationWillTerminate(_:)),
            name: NSApplication.willTerminateNotification, object: nil)
    }

    func publish(snapshot: HardwareSnapshot, status: ControlStatus,
                 presets: [FixedRPMPreset], curves: [FanCurve], statusWord: StatusWord?) {
        let fans: [WidgetSnapshot.Fan]
        let fanState: WidgetSnapshot.FanState
        switch snapshot.fans {
        case .available(let readings):
            fans = readings.map { .init(id: $0.id, rpm: $0.rpm.finite) }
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
        record(
            WidgetSnapshot(
                sampledAt: snapshot.sampledAt, temperature: (snapshot.primaryTemperature?.celsius).finite,
                fans: fans, fanState: fanState, mode: status.title(presets: presets, curves: curves),
                systemWatts: snapshot.power.systemWatts.finite, temperatureHistory: [],
                statusLevel: statusWord.map { WidgetSnapshot.StatusLevel($0.level) },
                statusReason: statusWord?.reason,
                pressure: WidgetSnapshot.Pressure(rawValue: snapshot.pressure.rawValue),
                temperatureSourceTitle: snapshot.primaryTemperatureSource.title),
            now: Date())
    }

    /// Folds one sample into history and writes when due. A source change turns prior values into gaps.
    /// `reading.temperatureHistory` is ignored.
    func record(_ reading: WidgetSnapshot, now: Date) {
        if let latest, latest.temperatureSourceTitle != reading.temperatureSourceTitle {
            // The payload has no source metadata per point, so retain timestamps but invalidate
            // values from the previous source to prevent joining the two trends.
            for index in closedHistory.indices {
                closedHistory[index] = .init(date: closedHistory[index].date, celsius: nil)
            }
            if var current = bucket {
                current.sum = 0
                current.count = 0
                bucket = current
            }
        }
        accumulate(date: reading.sampledAt, celsius: reading.temperature)
        latest = reading
        let changed = lastAttempted.map {
            $0.statusLevel != reading.statusLevel || $0.mode != reading.mode
                || $0.fanState != reading.fanState || $0.pressure != reading.pressure
                || $0.temperatureSourceTitle != reading.temperatureSourceTitle
        } ?? true
        let due: Bool
        if let lastWriteAttempt, now >= lastWriteAttempt {
            let elapsed = now.timeIntervalSince(lastWriteAttempt)
            due = elapsed >= Self.writeInterval || (changed && elapsed >= Self.changeWriteInterval)
        } else {
            due = true
        }
        guard due else { return }
        var payload = reading
        payload.temperatureHistory = history
        write(payload, now: now)
    }

    /// Writes the latest reading marked as stopped, so the widget says the app has quit instead of
    /// waiting for the stale interval.
    func markStopped(at date: Date) {
        guard var payload = latest else { return }
        payload.temperatureHistory = history
        payload.stoppedAt = date
        write(payload, now: date)
    }

    @objc private func applicationWillTerminate(_ notification: Notification) {
        markStopped(at: Date())
    }

    /// Closed minutes plus the open one, at most `historyMinutes` points, oldest first.
    var history: [WidgetSnapshot.TemperaturePoint] {
        guard let bucket else { return closedHistory }
        return closedHistory + [Self.point(bucket)]
    }

    private func accumulate(date: Date, celsius: Double?) {
        let index = Int((date.timeIntervalSinceReferenceDate / 60).rounded(.down))
        if let current = bucket, index != current.index {
            if index < current.index {
                // The clock went back: the old history no longer lines up.
                closedHistory.removeAll()
            } else {
                closedHistory.append(Self.point(current))
                if closedHistory.count > Self.historyMinutes - 1 {
                    closedHistory.removeFirst(closedHistory.count - (Self.historyMinutes - 1))
                }
            }
            bucket = nil
        }
        var updated = bucket ?? Bucket(index: index, lastDate: date)
        updated.lastDate = date
        if let celsius {
            updated.sum += celsius
            updated.count += 1
        }
        bucket = updated
    }

    private static func point(_ bucket: Bucket) -> WidgetSnapshot.TemperaturePoint {
        .init(date: bucket.lastDate, celsius: bucket.count > 0 ? bucket.sum / Double(bucket.count) : nil)
    }

    private func write(_ payload: WidgetSnapshot, now: Date) {
        var payload = payload
        let unit = defaults.string(forKey: SettingsKey.temperatureUnit).flatMap(TemperatureUnit.init(rawValue:))
        payload.temperatureUnit = unit == .fahrenheit ? .fahrenheit : .celsius
        if payload == lastPersisted {
            lastAttempted = payload
            lastWriteAttempt = now
            return
        }
        guard let storageURL else {
            if !reportedStorageFailure {
                logger.warning("Widget app group is not configured or is inaccessible")
                reportedStorageFailure = true
            }
            // Nothing can be written until the next launch; keep the cadence instead of retrying per sample.
            lastAttempted = payload
            lastWriteAttempt = now
            return
        }
        do {
            try encoder.encode(payload).write(to: storageURL, options: .atomic)
            reportedStorageFailure = false
        } catch {
            if !reportedStorageFailure {
                logger.error("Cannot write widget snapshot: \(error.localizedDescription, privacy: .public)")
                reportedStorageFailure = true
            }
            // Bound repeated disk errors to the normal cadence while still detecting urgent state changes.
            lastAttempted = payload
            lastWriteAttempt = now
            return
        }
        lastAttempted = payload
        lastPersisted = payload
        lastWriteAttempt = now
        reloadTimelines()
    }
}

extension WidgetSnapshot.StatusLevel {
    init(_ level: StatusWord.Level) {
        switch level {
        case .clear: self = .clear
        case .attention: self = .attention
        case .elevated: self = .elevated
        case .critical: self = .critical
        }
    }
}

private extension Optional where Wrapped == Double {
    var finite: Double? {
        guard let value = self, value.isFinite else { return nil }
        return value
    }
}
#endif
