import Foundation

package enum DailyToolsPlatformError: LocalizedError, Equatable, Sendable {
    case permissionDenied(String, DailyToolsPermission? = nil)
    case unavailable(String)
    case operationFailed(String)

    package var errorDescription: String? {
        switch self {
        case .permissionDenied(let detail, _), .unavailable(let detail), .operationFailed(let detail):
            detail
        }
    }
}
