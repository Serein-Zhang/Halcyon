import CryptoKit
import Foundation
import LicenseCore
import Testing
@testable import HalcyonCore

private struct StorageFailure: Error {}

private final class MemoryLicenseStorage: LicenseStorage {
    var items: [String: Data] = [:]
    var readFailures: Set<String> = []
    var writeFailures: Set<String> = []
    var deleteFailures: Set<String> = []
    private(set) var writeCalls = 0
    private(set) var deleteCalls = 0
    private(set) var writeCallsByAccount: [String: Int] = [:]
    private(set) var deleteCallsByAccount: [String: Int] = [:]

    func read(_ account: String) throws -> Data? {
        if readFailures.contains(account) { throw StorageFailure() }
        return items[account]
    }

    func write(_ data: Data, account: String) throws {
        writeCalls += 1
        writeCallsByAccount[account, default: 0] += 1
        if writeFailures.contains(account) { throw StorageFailure() }
        items[account] = data
    }

    func delete(_ account: String) throws {
        deleteCalls += 1
        deleteCallsByAccount[account, default: 0] += 1
        if deleteFailures.contains(account) { throw StorageFailure() }
        items[account] = nil
    }
}

private final class TestClock {
    var now = Date(timeIntervalSince1970: 1_795_000_000)

    func advance(days: Double) { now += days * 86_400 }
}

@MainActor
private func makeAccess(
    _ storage: MemoryLicenseStorage, _ clock: TestClock, key: Curve25519.Signing.PrivateKey
) -> ProAccess {
    ProAccess(storage: storage, publicKey: key.publicKey, now: { clock.now })
}

private func licence(for name: String, key: Curve25519.Signing.PrivateKey) throws -> String {
    try LicenseCodec.encode(
        LicensePayload(name: name, email: "owner@example.com", issued: Date(), id: UUID()),
        signingKey: key)
}

@Test @MainActor func embeddedPublicKeyIsUsable() {
    #expect(ProAccess.publicKey.rawRepresentation.count == 32)
}

@Test @MainActor func trialStartsAtTheFirstControlAttemptAndEnds() {
    let storage = MemoryLicenseStorage()
    let clock = TestClock()
    let access = makeAccess(storage, clock, key: Curve25519.Signing.PrivateKey())
    #expect(access.state == .trial(daysLeft: 14))
    #expect(access.canControlFans)
    #expect(storage.items[ProAccess.trialAccount] == nil)

    // Looking does not start the clock; asking to control does.
    clock.advance(days: 30)
    access.refresh()
    #expect(access.state == .trial(daysLeft: 14))
    #expect(access.requestFanControl())
    #expect(storage.items[ProAccess.trialAccount] != nil)

    clock.advance(days: 0.5)
    access.refresh()
    #expect(access.state == .trial(daysLeft: 14))
    clock.advance(days: 13)
    access.refresh()
    #expect(access.state == .trial(daysLeft: 1))
    clock.advance(days: 0.5)
    access.refresh()
    #expect(access.state == .expired)
    #expect(!access.canControlFans)
    #expect(!access.requestFanControl())
    #expect(access.fanControlRefusal() == String(localized: "试用已结束，风扇控制需要清晏 Pro。"))

    // A relaunch reads the same record.
    #expect(makeAccess(storage, clock, key: Curve25519.Signing.PrivateKey()).state == .expired)
}

@Test @MainActor func settingTheClockBackDoesNotReturnTrialDays() {
    let storage = MemoryLicenseStorage()
    let clock = TestClock()
    let access = makeAccess(storage, clock, key: Curve25519.Signing.PrivateKey())
    #expect(access.requestFanControl())
    clock.advance(days: 10)
    access.refresh()
    #expect(access.state == .trial(daysLeft: 4))

    clock.advance(days: -40)
    access.refresh()
    #expect(access.state == .trial(daysLeft: 4))
    // Time keeps counting from the earlier reading, here after a relaunch.
    clock.advance(days: 1)
    #expect(makeAccess(storage, clock, key: Curve25519.Signing.PrivateKey()).state == .trial(daysLeft: 3))
    clock.advance(days: 3)
    access.refresh()
    #expect(access.state == .expired)
    clock.advance(days: -100)
    access.refresh()
    #expect(access.state == .expired)
}

@Test @MainActor func licenceUnlocksAndPersistsUntilRemoved() throws {
    let key = Curve25519.Signing.PrivateKey()
    let storage = MemoryLicenseStorage()
    let clock = TestClock()
    let access = makeAccess(storage, clock, key: key)
    #expect(access.requestFanControl())
    clock.advance(days: 20)
    access.refresh()
    #expect(access.state == .expired)

    try access.activate(licenseText: "\n" + licence(for: "Serein Zhang", key: key) + "  \n")
    #expect(access.state == .licensed(owner: "Serein Zhang"))
    #expect(access.requestFanControl())
    #expect(makeAccess(storage, clock, key: key).state == .licensed(owner: "Serein Zhang"))

    // A licence that cannot be removed stays, as it would after a relaunch.
    storage.deleteFailures.insert(ProAccess.licenseAccount)
    #expect(throws: StorageFailure.self) { try access.deactivate() }
    #expect(access.state == .licensed(owner: "Serein Zhang"))
    storage.deleteFailures.remove(ProAccess.licenseAccount)
    try access.deactivate()
    #expect(access.state == .expired)
    #expect(storage.items[ProAccess.licenseAccount] == nil)
    #expect(makeAccess(storage, clock, key: key).state == .expired)
}

@Test @MainActor func rejectedLicencesChangeNothing() throws {
    let key = Curve25519.Signing.PrivateKey()
    let storage = MemoryLicenseStorage()
    let access = makeAccess(storage, TestClock(), key: key)
    let valid = try licence(for: "Serein Zhang", key: key)

    #expect(throws: LicenseActivationError.malformed) {
        try access.activate(licenseText: "HALCYON1-not-a-licence")
    }
    #expect(throws: LicenseActivationError.invalidSignature) {
        try access.activate(licenseText: licence(for: "Serein Zhang", key: Curve25519.Signing.PrivateKey()))
    }
    let signature = valid.split(separator: ".")[1]
    let forgedBody = LicenseCodec.base64URL(
        Data(#"{"email":"x@example.com","id":"6F1C2A52-8D7E-4C1B-9B0A-3E5F7A9C1D24","issued":"2026-11-26T00:00:00Z","name":"Mallory"}"#.utf8))
    #expect(throws: LicenseActivationError.invalidSignature) {
        try access.activate(licenseText: LicenseCodec.prefix + forgedBody + "." + signature)
    }
    #expect(access.state == .trial(daysLeft: 14))
    #expect(storage.items.isEmpty)
}

@Test @MainActor func unreadableLicenseAtStartupFailsClosedWithoutMutation() throws {
    let key = Curve25519.Signing.PrivateKey()
    let licenseData = try Data(licence(for: "Serein Zhang", key: key).utf8)
    let storage = MemoryLicenseStorage()
    storage.items[ProAccess.licenseAccount] = licenseData
    storage.readFailures.insert(ProAccess.licenseAccount)

    let access = makeAccess(storage, TestClock(), key: key)
    #expect(access.state == .unavailable)
    #expect(!access.canControlFans)
    #expect(storage.writeCalls == 0)
    #expect(storage.deleteCalls == 0)

    #expect(!access.requestFanControl())
    #expect(storage.writeCalls == 0)
    #expect(storage.deleteCalls == 0)
    #expect(storage.items[ProAccess.licenseAccount] == licenseData)
    #expect(storage.items[ProAccess.trialAccount] == nil)
}

@Test @MainActor func unreadableExistingTrialRecordFailsClosedWithoutMutation() {
    let storage = MemoryLicenseStorage()
    let access = makeAccess(storage, TestClock(), key: Curve25519.Signing.PrivateKey())
    #expect(access.requestFanControl())
    let trialData = storage.items[ProAccess.trialAccount]
    let writeCalls = storage.writeCalls
    let deleteCalls = storage.deleteCalls

    storage.readFailures.insert(ProAccess.trialAccount)
    access.refresh()
    #expect(access.state == .unavailable)
    #expect(!access.canControlFans)
    #expect(!access.requestFanControl())
    #expect(storage.writeCalls == writeCalls)
    #expect(storage.deleteCalls == deleteCalls)
    #expect(storage.items[ProAccess.trialAccount] == trialData)
}

@Test @MainActor func unreadableTrialRecordWithoutLicenseIsUnavailable() {
    let storage = MemoryLicenseStorage()
    storage.readFailures.insert(ProAccess.trialAccount)

    let access = makeAccess(storage, TestClock(), key: Curve25519.Signing.PrivateKey())
    #expect(access.state == .unavailable)
    #expect(!access.canControlFans)
    #expect(!access.requestFanControl())
    #expect(storage.items[ProAccess.licenseAccount] == nil)
    #expect(storage.writeCalls == 0)
    #expect(storage.deleteCalls == 0)
}

@Test @MainActor func corruptAndInvalidSignatureLicencesFallBackToTrialWithoutDeletion() throws {
    let trustedKey = Curve25519.Signing.PrivateKey()
    let invalidSignature = try Data(
        licence(for: "Other Owner", key: Curve25519.Signing.PrivateKey()).utf8)
    let invalidLicences = [Data("damaged licence data".utf8), invalidSignature]

    for licenseData in invalidLicences {
        let storage = MemoryLicenseStorage()
        storage.items[ProAccess.licenseAccount] = licenseData
        let access = makeAccess(storage, TestClock(), key: trustedKey)

        #expect(access.state == .trial(daysLeft: 14))
        #expect(storage.items[ProAccess.licenseAccount] == licenseData)
        #expect(storage.deleteCalls == 0)
        #expect(storage.writeCalls == 0)
    }
}

@Test @MainActor func refreshRetriesUnreadableLicenseWhenStorageRecovers() throws {
    let key = Curve25519.Signing.PrivateKey()
    let licenseData = try Data(licence(for: "Serein Zhang", key: key).utf8)
    let storage = MemoryLicenseStorage()
    storage.items[ProAccess.licenseAccount] = licenseData
    storage.readFailures.insert(ProAccess.licenseAccount)
    let access = makeAccess(storage, TestClock(), key: key)
    #expect(access.state == .unavailable)

    storage.readFailures.remove(ProAccess.licenseAccount)
    access.refresh()
    #expect(access.state == .licensed(owner: "Serein Zhang"))
    #expect(storage.writeCalls == 0)
    #expect(storage.deleteCalls == 0)
}

@Test @MainActor func refreshEntersTrialWhenUnreadableTrialStorageRecovers() {
    let storage = MemoryLicenseStorage()
    storage.readFailures.insert(ProAccess.trialAccount)
    let access = makeAccess(storage, TestClock(), key: Curve25519.Signing.PrivateKey())
    #expect(access.state == .unavailable)

    storage.readFailures.remove(ProAccess.trialAccount)
    access.refresh()
    #expect(access.state == .trial(daysLeft: 14))
    #expect(storage.writeCalls == 0)
    #expect(storage.deleteCalls == 0)
}

@Test @MainActor func activationSucceedsWhileStorageIsUnavailable() throws {
    let key = Curve25519.Signing.PrivateKey()
    let storage = MemoryLicenseStorage()
    storage.readFailures.insert(ProAccess.licenseAccount)
    let access = makeAccess(storage, TestClock(), key: key)
    #expect(access.state == .unavailable)

    try access.activate(licenseText: licence(for: "Serein Zhang", key: key))
    #expect(access.state == .licensed(owner: "Serein Zhang"))
    #expect(storage.writeCalls == 1)
    #expect(storage.writeCallsByAccount[ProAccess.licenseAccount] == 1)
    #expect(storage.deleteCalls == 0)
}

@Test @MainActor func requestFanControlStartsTrialAfterLicenseStorageRecovers() {
    let storage = MemoryLicenseStorage()
    storage.readFailures.insert(ProAccess.licenseAccount)
    let access = makeAccess(storage, TestClock(), key: Curve25519.Signing.PrivateKey())
    #expect(access.state == .unavailable)

    storage.readFailures.remove(ProAccess.licenseAccount)
    #expect(storage.items[ProAccess.licenseAccount] == nil)
    #expect(storage.items[ProAccess.trialAccount] == nil)
    #expect(access.requestFanControl())
    #expect(access.state == .trial(daysLeft: 14))
    #expect(storage.writeCalls == 1)
    #expect(storage.items[ProAccess.trialAccount] != nil)
}
