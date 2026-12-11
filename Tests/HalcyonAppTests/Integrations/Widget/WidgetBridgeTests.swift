import HalcyonTestSupport
import Foundation
import Testing

@testable import HalcyonApp

@Suite
struct WidgetSnapshotDecodingTests {
    private static let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func decode(_ json: String) -> WidgetSnapshot? {
        try? JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
    }

    @Test
    func aSnapshotWrittenByTheOlderAppStillDecodes() throws {
        // beta0.2 wrote a non-optional mode and none of the beta0.3 fields.
        let snapshot = try #require(decode("""
            {"sampledAt": 800000000, "temperature": 61.4, "fans": [{"id": 1, "rpm": 2400}, {"id": 0, "rpm": 2300}],
             "fanState": "available", "mode": "系统自动", "systemWatts": 12.5,
             "temperatureHistory": [{"date": 799999940, "celsius": 60.9}]}
            """))
        let readings = WidgetReadings(snapshot, at: Self.t0.addingTimeInterval(10))
        #expect(readings.freshness == .live)
        #expect(readings.temperature == 61.4)
        #expect(readings.fans == .speeds([2300, 2400]))
        #expect(readings.mode == "系统自动")
        #expect(readings.statusLevel == nil)
        #expect(readings.pressure == nil)
        #expect(readings.unit == .celsius)
        #expect(readings.history.count == 1)
    }

    @Test
    func missingOrMalformedFieldsDegradeToUnknownInsteadOfZero() throws {
        let snapshot = try #require(decode("""
            {"sampledAt": 800000000, "temperature": "hot", "fans": "none", "fanState": "spinning",
             "mode": "", "systemWatts": null, "statusLevel": "storm", "statusReason": "x",
             "pressure": "boiling", "temperatureUnit": "kelvin", "temperatureHistory": 3}
            """))
        let readings = WidgetReadings(snapshot, at: Self.t0)
        #expect(readings.freshness == .live)
        #expect(readings.temperature == nil)
        #expect(readings.fans == .unknown)
        #expect(readings.mode == nil)
        #expect(readings.systemWatts == nil)
        #expect(readings.statusLevel == nil)
        // A reason without a recognised status word is not shown.
        #expect(readings.statusReason == nil)
        #expect(readings.pressure == nil)
        #expect(readings.unit == .celsius)
        #expect(readings.history.isEmpty)
    }

    @Test
    func aSnapshotWithoutASampleTimeIsTreatedAsNoData() {
        #expect(decode(#"{"temperature": 50}"#) == nil)
        #expect(WidgetReadings(nil, at: Self.t0).freshness == .waiting)
        #expect(WidgetReadings(nil, at: Self.t0).updatedAt == nil)
    }

    @Test
    func fansWithoutAnyMeasuredSpeedAreUnknownAndFanlessStaysFanless() {
        var snapshot = Self.live()
        snapshot.fans = [.init(id: 0, rpm: nil), .init(id: 1, rpm: .nan)]
        #expect(WidgetFanReading(snapshot) == .unknown)
        snapshot.fans = [.init(id: 0, rpm: nil), .init(id: 1, rpm: 0)]
        // A measured 0 RPM is a real reading; an unreadable fan stays nil.
        #expect(WidgetFanReading(snapshot) == .speeds([nil, 0]))
        snapshot.fanState = .fanless
        #expect(WidgetFanReading(snapshot) == .fanless)
        snapshot.fanState = .unsupported
        #expect(WidgetFanReading(snapshot) == .unknown)
    }

    @Test
    func staleOrStoppedSnapshotsShowNoCurrentValues() {
        let snapshot = Self.live()
        let stale = WidgetReadings(snapshot, at: Self.t0.addingTimeInterval(WidgetSnapshot.staleInterval))
        #expect(stale.freshness == .stale(lastSample: Self.t0))
        #expect(stale.updatedAt == Self.t0)
        #expect(stale.temperature == nil && stale.statusLevel == nil && stale.pressure == nil)
        #expect(stale.fans == .unknown && stale.mode == nil && stale.systemWatts == nil)
        #expect(stale.history.isEmpty)

        var stopped = snapshot
        stopped.stoppedAt = Self.t0.addingTimeInterval(20)
        let quit = WidgetReadings(stopped, at: Self.t0.addingTimeInterval(30))
        #expect(quit.freshness == .stopped(at: Self.t0.addingTimeInterval(20)))
        #expect(quit.updatedAt == Self.t0.addingTimeInterval(20))
        #expect(quit.temperature == nil && quit.statusLevel == nil)

        let live = WidgetReadings(snapshot, at: Self.t0.addingTimeInterval(WidgetSnapshot.staleInterval - 1))
        #expect(live.freshness == .live)
        #expect(live.temperature == 58)
        #expect(live.statusLevel == .attention)
        #expect(live.pressure == .fair)
    }

    @Test
    func formattingNeverTurnsUnknownIntoANumber() {
        let locale = Locale(identifier: "en_US")
        #expect(WidgetFormat.temperature(nil, unit: .celsius, locale: locale) == nil)
        #expect(WidgetFormat.temperature(.nan, unit: .celsius, locale: locale) == nil)
        #expect(WidgetFormat.temperature(100, unit: .fahrenheit, locale: locale) == "212")
        #expect(WidgetFormat.rpm(-1, locale: locale) == nil)
        #expect(WidgetFormat.rpm(2412.6, locale: locale) == "2,413")
        #expect(WidgetFormat.watts(.infinity, locale: locale) == nil)
        #expect(WidgetFormat.watts(9.94, locale: locale) == "9.9")
    }

    static func live() -> WidgetSnapshot {
        WidgetSnapshot(
            sampledAt: t0, temperature: 58, fans: [.init(id: 0, rpm: 2100)], fanState: .available,
            mode: "系统自动", systemWatts: 8.2, temperatureHistory: [],
            statusLevel: .attention, statusReason: "内存压力偏高", pressure: .fair)
    }
}

@Suite @MainActor
struct WidgetBridgeWriteTests {
    private final class Harness {
        let directory: URL
        let url: URL
        let isolatedDefaults: IsolatedDefaults
        let defaults: UserDefaults
        var reloads = 0

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("halcyon-widget-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            url = directory.appendingPathComponent(WidgetSharedStorage.filename)
            let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.widget")
            self.isolatedDefaults = isolatedDefaults
            defaults = isolatedDefaults.defaults
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        var written: WidgetSnapshot? { WidgetSharedStorage.load(from: url) }
    }

    private func reading(_ offset: TimeInterval, celsius: Double? = 60, level: WidgetSnapshot.StatusLevel = .clear)
        -> WidgetSnapshot
    {
        var snapshot = WidgetSnapshotDecodingTests.live()
        snapshot.sampledAt = WidgetSnapshotDecodingTests.live().sampledAt.addingTimeInterval(offset)
        snapshot.temperature = celsius
        snapshot.statusLevel = level
        return snapshot
    }

    @Test
    func writesAtMostOncePerMinuteUnlessTheStatusChanges() throws {
        let harness = try Harness()
        defer { withExtendedLifetime(harness) {} }
        let bridge = WidgetBridge(storageURL: harness.url, defaults: harness.defaults) { harness.reloads += 1 }
        let start = reading(0).sampledAt

        bridge.record(reading(0), now: start)
        #expect(harness.reloads == 1)
        bridge.record(reading(2), now: start.addingTimeInterval(2))
        bridge.record(reading(30), now: start.addingTimeInterval(30))
        #expect(harness.reloads == 1)

        // A changed status word is written early, but not within the five-second floor.
        bridge.record(reading(33, level: .elevated), now: start.addingTimeInterval(33))
        #expect(harness.reloads == 2)
        #expect(harness.written?.statusLevel == .elevated)
        bridge.record(reading(35, level: .clear), now: start.addingTimeInterval(35))
        #expect(harness.reloads == 2)

        bridge.record(reading(93), now: start.addingTimeInterval(93))
        #expect(harness.reloads == 3)
        #expect(harness.written?.sampledAt == start.addingTimeInterval(93))
    }

    @Test
    func historyAveragesEachMinuteAndKeepsUnreadableMinutesAsGaps() throws {
        let harness = try Harness()
        defer { withExtendedLifetime(harness) {} }
        let bridge = WidgetBridge(storageURL: harness.url, defaults: harness.defaults) {}
        // Align to a minute boundary so the buckets are predictable.
        let base = (reading(0).sampledAt.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60
            - reading(0).sampledAt.timeIntervalSinceReferenceDate
        bridge.record(reading(base + 1, celsius: 50), now: reading(base + 1).sampledAt)
        bridge.record(reading(base + 31, celsius: 60), now: reading(base + 31).sampledAt)
        bridge.record(reading(base + 61, celsius: nil), now: reading(base + 61).sampledAt)
        bridge.record(reading(base + 121, celsius: 70), now: reading(base + 121).sampledAt)

        let history = bridge.history
        #expect(history.map(\.celsius) == [55, nil, 70])
        let written = try #require(harness.written)
        #expect(written.temperatureHistory.map(\.celsius) == [55, nil, 70])
    }

    @Test
    func changingPrimaryTemperatureSourceRefreshesWidgetAndRestartsItsTrend() throws {
        let harness = try Harness()
        defer { withExtendedLifetime(harness) {} }
        let bridge = WidgetBridge(storageURL: harness.url, defaults: harness.defaults) {}
        var chip = reading(0, celsius: 60)
        chip.temperatureSourceTitle = "Chip peak"
        bridge.record(chip, now: chip.sampledAt)

        var cpu = reading(5, celsius: 47)
        cpu.temperatureSourceTitle = "CPU average"
        bridge.record(cpu, now: cpu.sampledAt)

        let written = try #require(harness.written)
        let readings = WidgetReadings(written, at: cpu.sampledAt)
        #expect(readings.temperatureSourceTitle == "CPU average")
        #expect(readings.temperature == 47)
        #expect(readings.history.map(\.celsius) == [47])
    }
    @Test
    func switchingSourcesLeavesPreviousSourceMinutesMissing() throws {
        let harness = try Harness()
        defer { withExtendedLifetime(harness) {} }
        let bridge = WidgetBridge(storageURL: harness.url, defaults: harness.defaults) {}
        var chip = reading(0, celsius: 60)
        chip.temperatureSourceTitle = "Chip peak"
        bridge.record(chip, now: chip.sampledAt)

        var laterChip = reading(61, celsius: 61)
        laterChip.temperatureSourceTitle = "Chip peak"
        bridge.record(laterChip, now: laterChip.sampledAt)

        var cpu = reading(125, celsius: 47)
        cpu.temperatureSourceTitle = "CPU average"
        bridge.record(cpu, now: cpu.sampledAt)

        let written = try #require(harness.written)
        let readings = WidgetReadings(written, at: cpu.sampledAt)
        #expect(readings.history.map(\.celsius) == [nil, nil, 47])
    }


    @Test
    func historyKeepsTheLastHour() throws {
        let harness = try Harness()
        defer { withExtendedLifetime(harness) {} }
        let bridge = WidgetBridge(storageURL: harness.url, defaults: harness.defaults) {}
        for minute in 0..<90 {
            let sample = reading(TimeInterval(minute * 60))
            bridge.record(sample, now: sample.sampledAt)
        }
        #expect(bridge.history.count == WidgetBridge.historyMinutes)
    }

    @Test
    func quittingMarksTheSnapshotAsStoppedAndRecordsTheUnit() throws {
        let harness = try Harness()
        defer { withExtendedLifetime(harness) {} }
        harness.defaults.set("fahrenheit", forKey: "halcyon.settings.temperatureUnit")
        var reloads = 0
        let bridge = WidgetBridge(storageURL: harness.url, defaults: harness.defaults) { reloads += 1 }
        let sample = reading(0)
        bridge.record(sample, now: sample.sampledAt)
        #expect(harness.written?.temperatureUnit == .fahrenheit)
        #expect(harness.written?.stoppedAt == nil)
        #expect(reloads == 1)

        let quit = sample.sampledAt.addingTimeInterval(12)
        bridge.markStopped(at: quit)
        let written = try #require(harness.written)
        #expect(written.stoppedAt == quit)
        #expect(WidgetReadings(written, at: quit).freshness == .stopped(at: quit))
        bridge.markStopped(at: quit)
        #expect(reloads == 2)
    }

    @Test
    func failedWritesWaitForTheNormalCadenceBeforeRetrying() throws {
        let harness = try Harness()
        defer { withExtendedLifetime(harness) {} }
        let missingURL = harness.url
            .appendingPathComponent("unavailable", isDirectory: true)
            .appendingPathComponent(WidgetSharedStorage.filename, isDirectory: false)
        var reloads = 0
        let bridge = WidgetBridge(storageURL: missingURL, defaults: harness.defaults) { reloads += 1 }
        let start = reading(0).sampledAt

        bridge.record(reading(0), now: start)
        #expect(WidgetSharedStorage.load(from: missingURL) == nil)
        try FileManager.default.createDirectory(
            at: missingURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        bridge.record(reading(1), now: start.addingTimeInterval(1))
        #expect(WidgetSharedStorage.load(from: missingURL) == nil)
        #expect(reloads == 0)

        bridge.record(reading(60), now: start.addingTimeInterval(60))
        #expect(WidgetSharedStorage.load(from: missingURL)?.sampledAt == start.addingTimeInterval(60))
        #expect(reloads == 1)
    }

    @Test
    func fanModeChangeIsPublishedAtTheFiveSecondFloor() throws {
        let harness = try Harness()
        defer { withExtendedLifetime(harness) {} }
        var reloads = 0
        let bridge = WidgetBridge(storageURL: harness.url, defaults: harness.defaults) { reloads += 1 }
        let start = reading(0).sampledAt
        bridge.record(reading(0), now: start)

        var changed = reading(4)
        changed.mode = "强劲"
        bridge.record(changed, now: start.addingTimeInterval(4))
        #expect(reloads == 1)

        changed = reading(5)
        changed.mode = "强劲"
        bridge.record(changed, now: start.addingTimeInterval(5))
        #expect(reloads == 2)
        #expect(harness.written?.mode == "强劲")
    }

    @Test
    func aMissingAppGroupNeverWritesOrReloads() {
        var reloads = 0
        let bridge = WidgetBridge(storageURL: nil, defaults: .standard) { reloads += 1 }
        let sample = reading(0)
        bridge.record(sample, now: sample.sampledAt)
        bridge.markStopped(at: sample.sampledAt)
        #expect(reloads == 0)
    }
}

@Suite
struct WidgetDeepLinkTests {
    private func destination(_ string: String, hidden: Set<SidebarPage> = []) -> SidebarPage? {
        SidebarPage.widgetDestination(for: URL(string: string)!) { !hidden.contains($0) }
    }

    @Test
    func knownPagesOpen() {
        #expect(destination("halcyon://page/overview") == .overview)
        #expect(destination("halcyon://page/sensors") == .sensors)
        #expect(destination("HALCYON://PAGE/fanControl") == .fanControl)
        #expect(destination("halcyon://page/extensions") == .extensions)
        for page in SidebarPage.allCases {
            #expect(destination(WidgetLink.url(page: page.rawValue).absoluteString) == page)
        }
    }

    @Test func theBareSchemeReopensWithoutSelectingAPage() throws {
        let url = try #require(URL(string: "halcyon://"))
        #expect(MainWindowDeepLink(url: url, isVisible: { _ in true }) == .currentPage)
    }

    @Test
    func aPageWhoseModuleIsOffFallsBackToTheOverview() {
        #expect(destination("halcyon://page/fanControl", hidden: [.fanControl]) == .overview)
    }

    @Test
    func anythingElseIsIgnored() {
        #expect(destination("halcyon://page/unknown") == nil)
        #expect(destination("halcyon://page/") == nil)
        #expect(destination("halcyon://page") == nil)
        #expect(destination("halcyon://action/sensors") == nil)
        #expect(destination("halcyon://fan/fanControl") == nil)
        #expect(destination("halcyon://page/sensors?mode=max") == nil)
        #expect(destination("halcyon://page/sensors#top") == nil)
        #expect(destination("halcyon://page/sensors/extra") == nil)
        #expect(destination("halcyon://page//sensors") == nil)
        #expect(destination("halcyon://user@page/sensors") == nil)
        #expect(destination("halcyon://page:8080/sensors") == nil)
        #expect(destination("https://page/sensors") == nil)
        #expect(destination("file:///page/sensors") == nil)
    }
}
