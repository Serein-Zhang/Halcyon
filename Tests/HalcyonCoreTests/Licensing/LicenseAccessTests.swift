import CryptoKit
import Foundation
import LicenseCore
import Testing
@testable import HalcyonCore

private struct StorageFailure: Error {}

private final class MemoryLicenseStorage: LicenseStorage {
    var items: [String: Data] = [:]
    var failsReads = false
    var failsDeletes = false

    func read(_ account: String) throws -> Data? {
        if failsReads { throw StorageFailure() }
        return items[account]
    }

    func write(_ data: Data, account: String) throws { items[account] = data }

    func delete(_ account: String) throws {
        if failsDeletes { throw StorageFailure() }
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
    storage.failsDeletes = true
    #expect(throws: StorageFailure.self) { try access.deactivate() }
    #expect(access.state == .licensed(owner: "Serein Zhang"))
    storage.failsDeletes = false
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

@Test @MainActor func unreadableTrialRecordFailsClosed() {
    let storage = MemoryLicenseStorage()
    let access = makeAccess(storage, TestClock(), key: Curve25519.Signing.PrivateKey())
    #expect(access.requestFanControl())
    storage.failsReads = true
    #expect(!access.requestFanControl())
    #expect(access.state == .expired)

    storage.items[ProAccess.trialAccount] = Data("garbage".utf8)
    storage.failsReads = false
    access.refresh()
    #expect(access.state == .expired)
}
