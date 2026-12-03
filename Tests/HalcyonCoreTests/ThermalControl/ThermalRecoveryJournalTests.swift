import Foundation
import HalcyonCore
import HalcyonPlatform
import Testing

private func recoveryJournalData(
    version: String = "1",
    processes: [String],
    brightness: String? = nil
) -> Data {
    let brightnessField = brightness.map { ",\"brightness\":\($0)" } ?? ""
    let json = "{\"version\":\(version),\"processes\":[\(processes.joined(separator: ","))]\(brightnessField)}"
    return Data(json.utf8)
}

private func processJSON(
    pid: String = "123",
    uid: String = "501",
    seconds: String = "1700000000",
    microseconds: String = "100"
) -> String {
    "{\"pid\":\(pid),\"uid\":\(uid),\"seconds\":\(seconds),\"microseconds\":\(microseconds)}"
}

private func brightnessJSON(
    displayUUID: String = "A1B2C3D4-E5F6-4789-ABCD-0123456789AB",
    original: String = "0.75",
    applied: String = "0.45"
) -> String {
    "{\"displayUUID\":\"\(displayUUID)\",\"original\":\(original),\"applied\":\(applied)}"
}

@Test func thermalRecoveryJournalRoundTripsValidRecords() throws {
    let displayUUID = try #require(UUID(uuidString: "A1B2C3D4-E5F6-4789-ABCD-0123456789AB"))
    let process = ThermalProcessIdentity(pid: 123, uid: 501, seconds: 1_700_000_000, microseconds: 100)
    let brightness = ThermalBrightnessRecord(displayUUID: displayUUID, original: 0.75, applied: 0.45)
    let expected = ThermalRecoveryJournal(processes: [process], brightness: brightness)

    let decoded = try ThermalRecoveryJournal.decode(
        recoveryJournalData(processes: [processJSON()], brightness: brightnessJSON())
    )
    #expect(decoded == expected)

    let encoded = try JSONEncoder().encode(decoded)
    #expect(try ThermalRecoveryJournal.decode(encoded) == expected)
}

@Test func omittedBrightnessIsAValidJournal() throws {
    let journal = try ThermalRecoveryJournal.decode(recoveryJournalData(processes: []))

    #expect(journal == ThermalRecoveryJournal())
    #expect(journal.brightness == nil)
}

@Test func thermalRecoveryJournalRejectsCorruptVersionsAndInvalidValues() {
    let validProcess = processJSON()
    let invalidBrightRecords = [
        brightnessJSON(original: "-0.01", applied: "0.0"),
        brightnessJSON(original: "1.01", applied: "0.45"),
        brightnessJSON(original: "0.75", applied: "-0.01"),
        brightnessJSON(original: "0.75", applied: "1.01"),
        brightnessJSON(original: "0.75", applied: "0.75"),
        brightnessJSON(original: "0.75", applied: "0.8"),
    ]
    let invalidJournals = [
        Data("{".utf8),
        recoveryJournalData(version: "0", processes: [validProcess]),
        recoveryJournalData(version: "2", processes: [validProcess]),
        recoveryJournalData(version: "1", processes: [processJSON(pid: "0")]),
        recoveryJournalData(version: "1", processes: [processJSON(pid: "1")]),
        recoveryJournalData(version: "1", processes: [processJSON(microseconds: "1000000")]),
        recoveryJournalData(version: "1", processes: [processJSON(microseconds: "-1")]),
        recoveryJournalData(version: "1", processes: [processJSON(uid: "-1")]),
        recoveryJournalData(version: "1", processes: [processJSON(uid: "4294967296")]),
        recoveryJournalData(version: "1", processes: [validProcess, processJSON(uid: "502")]),
    ] + invalidBrightRecords.map { recoveryJournalData(processes: [], brightness: $0) }

    for data in invalidJournals {
        #expect(throws: (any Error).self) {
            try ThermalRecoveryJournal.decode(data)
        }
    }
}

@Test func processRecoveryRequiresTheSamePIDOwnerAndStartTime() {
    let recorded = ThermalProcessIdentity(pid: 123, uid: 501, seconds: 1_700_000_000, microseconds: 100)

    #expect(ThermalProcessRecovery.shouldRestore(recorded, current: recorded))
    #expect(!ThermalProcessRecovery.shouldRestore(recorded, current: nil))
    #expect(!ThermalProcessRecovery.shouldRestore(
        recorded,
        current: ThermalProcessIdentity(pid: 124, uid: 501, seconds: 1_700_000_000, microseconds: 100)
    ))
    #expect(!ThermalProcessRecovery.shouldRestore(
        recorded,
        current: ThermalProcessIdentity(pid: 123, uid: 502, seconds: 1_700_000_000, microseconds: 100)
    ))
    #expect(!ThermalProcessRecovery.shouldRestore(
        recorded,
        current: ThermalProcessIdentity(pid: 123, uid: 501, seconds: 1_700_000_001, microseconds: 100)
    ))
    #expect(!ThermalProcessRecovery.shouldRestore(
        recorded,
        current: ThermalProcessIdentity(pid: 123, uid: 501, seconds: 1_700_000_000, microseconds: 101)
    ))
}

@Test func brightnessRecoverySkipsUserChangesAndDifferentDisplays() {
    let displayUUID = UUID(uuidString: "A1B2C3D4-E5F6-4789-ABCD-0123456789AB")!
    let record = ThermalBrightnessRecord(displayUUID: displayUUID, original: 0.75, applied: 0.45)

    #expect(record.shouldRestore(displayUUID: displayUUID, current: 0.45))
    #expect(record.shouldRestore(displayUUID: displayUUID, current: 0.455))
    #expect(!record.shouldRestore(displayUUID: displayUUID, current: 0.70))
    #expect(!record.shouldRestore(displayUUID: UUID(), current: 0.45))
}

@Test func thermalRecoveryJournalRetainsOnlyUnresolvedOrUnselectedAdjustments() {
    let first = ThermalProcessIdentity(pid: 123, uid: 501, seconds: 1_700_000_000, microseconds: 100)
    let second = ThermalProcessIdentity(pid: 456, uid: 501, seconds: 1_700_000_010, microseconds: 100)
    let brightness = ThermalBrightnessRecord(displayUUID: UUID(), original: 0.75, applied: 0.45)
    var journal = ThermalRecoveryJournal(processes: [first, second], brightness: brightness)

    journal.resolve(workloads: true, display: false, onlyPID: first.pid) { target in
        #expect(target == first)
        return true
    } restoreBrightness: { _ in
        Issue.record("selective process recovery attempted a brightness write")
        return false
    }
    #expect(journal.processes == [second])
    #expect(journal.brightness == brightness)

    journal.resolve(workloads: true, display: true, onlyPID: nil) { _ in
        false
    } restoreBrightness: { _ in
        true
    }
    #expect(journal.processes == [second])
    #expect(journal.brightness == nil)
}
