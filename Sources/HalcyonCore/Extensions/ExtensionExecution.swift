import Foundation
import HalcyonPlatform

package enum ExtensionExecutionError: LocalizedError, Sendable {
    case definitionChanged(ExtensionCandidate)
    case invalidAction

    package var errorDescription: String? {
        switch self {
        case .definitionChanged(let candidate):
            if !candidate.issues.isEmpty {
                return candidate.issues.map(\.localizedDescription).joined(separator: "\n")
            }
            return String(localized: "扩展已改动，需要重新确认。")
        case .invalidAction:
            return String(localized: "扩展动作标识无效。")
        }
    }
}

package enum ExtensionExecution {
    package static func run(
        _ definition: ExtensionDefinition, paths: ExtensionPaths, request: ExtensionRequest
    ) async throws -> ExtensionOutput {
        switch (request.trigger, request.action) {
        case (.action, .some(let action)) where ExtensionActionID.isValid(action): break
        case (.manual, .none), (.schedule, .none): break
        default: throw ExtensionExecutionError.invalidAction
        }
        let input = try request.encoded()
        let result = try await ExtensionProcessRunner.run(preparing: {
            let dataDirectory = try paths.prepareDataDirectory(for: definition.manifest.id)
            // Omit work above from the path-based verification-to-spawn window. macOS does not
            // provide a descriptor-based posix_spawn; this is a user consent check, not isolation.
            let candidate = ExtensionCatalog.inspect(directory: definition.source, locale: request.locale)
            guard let current = candidate.definition,
                  current.manifest.id == definition.manifest.id,
                  current.fingerprint == definition.fingerprint else {
                throw ExtensionExecutionError.definitionChanged(candidate)
            }
            return ExtensionProcessInvocation(
                executable: current.executable, arguments: current.manifest.arguments,
                directory: current.directory, dataDirectory: dataDirectory,
                id: current.manifest.id, timeout: current.manifest.timeout,
                locale: request.locale.rawValue, version: request.halcyonVersion,
                trigger: request.trigger.rawValue, action: request.action, input: input)
        })
        return try ExtensionOutput.parse(result.stdout)
    }
}
