import Foundation
import CryptoKit
import LicenseCore
import os

/// Whether this copy may control fans. Monitoring is free.
package enum ProState: Equatable, Sendable {
    case licensed(owner: String)
    /// Days left in the trial, a started day counting as a whole one. Shows the full length until
    /// the trial starts, which is the first attempt to control the fans.
    case trial(daysLeft: Int)
    case expired
    /// A licence or trial record exists in the keychain but could not be read without asking the
    /// user (typically a differently signed development build). Fan control stays off, and nothing
    /// is written or deleted until a later read succeeds.
    case unavailable
}

enum LicenseActivationError: LocalizedError, Equatable {
    case malformed
    case invalidSignature
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .malformed: String(localized: "这不是完整的清晏许可证。请粘贴收到的整段许可证文本。")
        case .invalidSignature: String(localized: "许可证校验失败：内容被改动，或不是为清晏签发的。")
        case .storage(let reason): String(localized: "无法保存许可证：\(reason)")
        }
    }
}

/// Pro gate for fan control (non-automatic modes, presets, curves, automatic rules).
@MainActor
package final class ProAccess: ObservableObject {
    @Published package private(set) var state: ProState

    package var canControlFans: Bool {
        switch state {
        case .licensed, .trial: true
        case .expired, .unavailable: false
        }
    }

    /// For `PanelState(controlAllowed:)`: nil when fan control may proceed (starting the trial on
    /// the first attempt), otherwise the reason to show.
    package func fanControlRefusal() -> String? {
        if requestFanControl() { return nil }
        if state == .unavailable {
            return String(localized: "暂时无法读取许可证，风扇控制已暂停。")
        }
        return String(localized: "试用已结束，风扇控制需要清晏 Pro。")
    }

    static let trialDays = 14
    /// Ed25519 public key of the licence signer (`LicenseTool keygen`). The private key stays outside
    /// the repository; see docs/release/RELEASING.md.
    static let publicKey = try! Curve25519.Signing.PublicKey(
        rawRepresentation: Data(base64Encoded: "kurxLaV1avV8cjfXid09lE8JjoyQnMjkV78HZfOTo8Q=")!)
    static let licenseAccount = "license"
    static let trialAccount = "trial"

    package static let shared: ProAccess = {
        let access = ProAccess(storage: KeychainLicenseStorage(), publicKey: publicKey, now: Date.init)
        // A running copy notices the trial ending without a relaunch.
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak access] _ in
            MainActor.assumeIsolated { access?.refresh() }
        }
        return access
    }()

    /// Trial bookkeeping. Time counts only while the clock moves forward: setting the clock back
    /// re-anchors `lastSeen` without returning any `used` time, and time keeps counting from the
    /// new reading. Saved hourly and on every rollback.
    struct TrialRecord: Codable, Equatable {
        /// Trial seconds used so far.
        var used: TimeInterval
        /// The clock reading `used` was brought up to date at.
        var lastSeen: Date
    }

    private static let log = Logger(subsystem: "com.serein.halcyon", category: "license")
    private let storage: any LicenseStorage
    private let publicKey: Curve25519.Signing.PublicKey
    private let now: () -> Date
    private var license: LicensePayload?
    /// The licence item exists but the last read of it failed; retried by `refresh()`.
    private var licenseUnreadable = false

    init(storage: any LicenseStorage, publicKey: Curve25519.Signing.PublicKey, now: @escaping () -> Date) {
        self.storage = storage
        self.publicKey = publicKey
        self.now = now
        state = .trial(daysLeft: Self.trialDays)
        loadStoredLicense()
        state = currentState()
    }

    /// Call when the user asks for a non-automatic fan mode: starts the trial on first use and
    /// re-evaluates it. Returns `canControlFans`.
    func requestFanControl() -> Bool {
        if licenseUnreadable { loadStoredLicense() }
        // While a licence may exist but cannot be read, the trial is not started either.
        if license == nil, !licenseUnreadable {
            do {
                if try readTrial() == nil {
                    try writeTrial(TrialRecord(used: 0, lastSeen: now()))
                }
            } catch {
                // An unreadable record fails closed in `publishState()`; a failed first write is
                // retried on the next request.
                Self.log.error("trial start: \(error.localizedDescription, privacy: .public)")
            }
        }
        // No second licence read: a licence that turned readable here would otherwise skip the
        // trial start above and report a trial that never began.
        publishState()
        return canControlFans
    }

    /// Verifies and stores a licence. Throws `LicenseActivationError`; on failure nothing changes.
    package func activate(licenseText: String) throws {
        let text = licenseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: LicensePayload
        do {
            payload = try LicenseCodec.decode(text, publicKey: publicKey)
        } catch LicenseFormatError.invalidSignature {
            throw LicenseActivationError.invalidSignature
        } catch {
            throw LicenseActivationError.malformed
        }
        do {
            try storage.write(Data(text.utf8), account: Self.licenseAccount)
        } catch {
            throw LicenseActivationError.storage(error.localizedDescription)
        }
        license = payload
        licenseUnreadable = false
        refresh()
    }

    /// Removes the licence from this Mac; the trial state (usually expired) applies again. When the
    /// keychain item cannot be deleted, throws that error (a `KeychainError`) and keeps the licence,
    /// since it would return at the next launch anyway.
    package func deactivate() throws {
        try storage.delete(Self.licenseAccount)
        license = nil
        licenseUnreadable = false
        refresh()
    }

    package func refresh() {
        if licenseUnreadable { loadStoredLicense() }
        publishState()
    }

    private func publishState() {
        let updated = currentState()
        if state != updated { state = updated }
    }

    private func currentState() -> ProState {
        if let license { return .licensed(owner: license.name) }
        return licenseUnreadable ? .unavailable : trialState()
    }

    /// A keychain read failure marks the licence unreadable rather than absent, so it is neither
    /// replaced by a trial nor overwritten. A licence that reads but does not verify counts as absent.
    private func loadStoredLicense() {
        let data: Data?
        do {
            data = try storage.read(Self.licenseAccount)
        } catch {
            Self.log.error("stored licence unreadable: \(String(describing: error), privacy: .public)")
            license = nil
            licenseUnreadable = true
            return
        }
        licenseUnreadable = false
        guard let data else {
            license = nil
            return
        }
        do {
            license = try LicenseCodec.decode(String(decoding: data, as: UTF8.self), publicKey: publicKey)
        } catch {
            Self.log.error("stored licence: \(String(describing: error), privacy: .public)")
            license = nil
        }
    }

    private func trialState() -> ProState {
        let stored: Data?
        do {
            stored = try storage.read(Self.trialAccount)
        } catch {
            // Exists but cannot be read now: not known to be over, and must not restart the trial.
            Self.log.error("trial record unreadable: \(String(describing: error), privacy: .public)")
            return .unavailable
        }
        do {
            guard let stored else { return .trial(daysLeft: Self.trialDays) }
            var record = try JSONDecoder().decode(TrialRecord.self, from: stored)
            let current = now()
            let advance = current.timeIntervalSince(record.lastSeen)
            record.used += max(advance, 0)
            record.lastSeen = current
            if advance < 0 || advance >= 3600 {
                do {
                    try writeTrial(record)
                } catch {
                    Self.log.error("trial update: \(error.localizedDescription, privacy: .public)")
                }
            }
            let remaining = Double(Self.trialDays) * 86_400 - record.used
            guard remaining > 0 else { return .expired }
            return .trial(daysLeft: min(Self.trialDays, Int((remaining / 86_400).rounded(.up))))
        } catch {
            // Fails closed: a record that reads but does not decode must not restart the trial.
            Self.log.error("trial record: \(error.localizedDescription, privacy: .public)")
            return .expired
        }
    }

    private func readTrial() throws -> TrialRecord? {
        guard let data = try storage.read(Self.trialAccount) else { return nil }
        return try JSONDecoder().decode(TrialRecord.self, from: data)
    }

    private func writeTrial(_ record: TrialRecord) throws {
        try storage.write(try JSONEncoder().encode(record), account: Self.trialAccount)
    }
}
