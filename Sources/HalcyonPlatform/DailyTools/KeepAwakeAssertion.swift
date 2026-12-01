import Foundation
import IOKit
import IOKit.pwr_mgt

@MainActor
package final class KeepAwakeAssertion: KeepAwakeSystem {
    private struct Assertion: Sendable {
        let id: IOPMAssertionID
        let name: String
    }

    // CFSTR macros in IOPMLib.h are not imported as Swift constants.
    private enum Property {
        static let name = "AssertName"
        static let type = "AssertType"
        static let level = "AssertLevel"
        static let timeout = "TimeoutSeconds"
        static let timeoutAction = "TimeoutAction"
    }

    private enum AssertionType {
        static let system = "PreventUserIdleSystemSleep"
        static let display = "PreventUserIdleDisplaySleep"
    }

    private var assertion: Assertion?

    package init() {}

    deinit {
        if let assertion {
            _ = Self.release(assertion)
        }
    }

    package var hasResources: Bool { assertion != nil }

    package func readMode() throws -> KeepAwakeMode? {
        guard let assertion else { return nil }
        guard let properties = Self.copyProperties(assertion.id) else {
            // CopyProperties does not distinguish an expired ID from a failed read.
            // Confirm absence separately without discarding the handle needed by disable().
            try confirmNoActiveAssertion(named: assertion.name)
            return nil
        }

        guard let name = properties[Property.name] as? String else { throw Self.unconfirmed }
        guard name == assertion.name else { return nil }
        guard let level = properties[Property.level] as? Int else { throw Self.unconfirmed }
        if level == Int(kIOPMAssertionLevelOff) { return nil }
        guard level == Int(kIOPMAssertionLevelOn) else { throw Self.unconfirmed }
        switch properties[Property.type] as? String {
        case AssertionType.system: return .system
        case AssertionType.display: return .display
        default: throw Self.unconfirmed
        }
    }

    package func enable(_ mode: KeepAwakeMode, for seconds: TimeInterval?) throws {
        if let seconds, !seconds.isFinite || seconds <= 0 {
            throw DailyToolsPlatformError.operationFailed(String(localized: "保持唤醒的时长必须是有限的正数。"))
        }
        try disable()

        let name = "Halcyon Daily Tools: Keep Awake [\(UUID().uuidString)]"
        var properties: [String: Any] = [
            Property.name: name,
            Property.type: mode == .system ? AssertionType.system : AssertionType.display,
            Property.level: kIOPMAssertionLevelOn,
        ]
        if let seconds {
            properties[Property.timeout] = seconds
            properties[Property.timeoutAction] = "TimeoutActionRelease"
        }
        var id = IOPMAssertionID(kIOPMNullAssertionID)
        let status = IOPMAssertionCreateWithProperties(properties as CFDictionary, &id)
        guard status == kIOReturnSuccess, id != IOPMAssertionID(kIOPMNullAssertionID) else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "无法开始保持唤醒（系统状态码 \(String(status))）。"))
        }
        assertion = Assertion(id: id, name: name)
    }

    package func disable() throws {
        guard let assertion else { return }
        let status = Self.release(assertion)
        // powerd can return BadArgument for an ID that was already released by its timeout.
        guard status == kIOReturnSuccess || status == kIOReturnNotFound || status == kIOReturnBadArgument else {
            throw DailyToolsPlatformError.operationFailed(String(localized: "无法停止保持唤醒（系统状态码 \(String(status))）。"))
        }
        self.assertion = nil
    }

    private nonisolated static func copyProperties(_ id: IOPMAssertionID) -> NSDictionary? {
        IOPMAssertionCopyProperties(id)?.takeRetainedValue() as NSDictionary?
    }

    private nonisolated static func release(_ assertion: Assertion) -> IOReturn {
        // A stale ID must not release a different assertion occupying the same slot.
        if let name = copyProperties(assertion.id)?[Property.name] as? String, name != assertion.name {
            return kIOReturnSuccess
        }
        return IOPMAssertionRelease(assertion.id)
    }

    private func confirmNoActiveAssertion(named name: String) throws {
        var snapshot: Unmanaged<CFDictionary>?
        let status = IOPMCopyAssertionsByProcess(&snapshot)
        guard status == kIOReturnSuccess, let snapshot else { throw Self.unconfirmed }
        let processes = snapshot.takeRetainedValue() as NSDictionary
        let pid = NSNumber(value: ProcessInfo.processInfo.processIdentifier)
        guard let entries = processes[pid] else { return }
        guard let assertions = entries as? [NSDictionary] else { throw Self.unconfirmed }
        for properties in assertions {
            guard let listedName = properties[Property.name] as? String, listedName != name else {
                throw Self.unconfirmed
            }
        }
    }

    private static var unconfirmed: DailyToolsPlatformError {
        .unavailable(String(localized: "无法确认系统的保持唤醒状态。"))
    }
}
