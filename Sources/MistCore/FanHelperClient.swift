// Direct (website) edition only; App Store builds (`-DAPP_STORE`) have no helper to connect to.
#if !APP_STORE
import Foundation
import os

package enum FanHelperError: LocalizedError, Equatable, Sendable {
    case unreachable(String)
    case invalidReply

    package var errorDescription: String? {
        switch self {
        case .unreachable(let detail): String(localized: "无法连接后台助手：\(detail)")
        case .invalidReply: String(localized: "后台助手返回了无法识别的回复。")
        }
    }
}

/// The app's connection to the resident helper. The helper ties control ownership to this
/// connection and hands the fans back when it ends, so it stays open while the app runs.
package actor FanHelperClient {
    private static let timeout: TimeInterval = 3
    private var connection: NSXPCConnection?
    private var generation = 0

    package init() {}

    package func send(_ request: HelperRequest) async throws -> HelperReply {
        let payload = try JSONEncoder().encode(request)
        let connection = currentConnection()
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { @Sendable error in
                once.resume(throwing: FanHelperError.unreachable(error.localizedDescription))
            }
            guard let helper = proxy as? FanHelperXPC else {
                once.resume(throwing: FanHelperError.unreachable(String(localized: "后台助手接口不可用。")))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.timeout) { @Sendable in
                once.resume(throwing: FanHelperError.unreachable(String(localized: "后台助手 3 秒内没有响应。")))
            }
            helper.perform(payload) { @Sendable reply in once.resume(returning: reply) }
        }
        do {
            return try JSONDecoder().decode(HelperReply.self, from: data)
        } catch {
            throw FanHelperError.invalidReply
        }
    }

    /// Increments whenever a new connection is opened, e.g. after the helper restarted.
    package func connectionGeneration() -> Int { generation }

    package func drop() {
        connection?.invalidate()
        connection = nil
    }

    private func currentConnection() -> NSXPCConnection {
        if let connection { return connection }
        let connection = NSXPCConnection(machServiceName: FanHelper.label, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: FanHelperXPC.self)
        let id = ObjectIdentifier(connection)
        connection.interruptionHandler = { @Sendable [weak self] in
            guard let self else { return }
            Task { await self.forget(id) }
        }
        connection.invalidationHandler = { @Sendable [weak self] in
            guard let self else { return }
            Task { await self.forget(id) }
        }
        connection.resume()
        generation += 1
        self.connection = connection
        return connection
    }

    private func forget(_ id: ObjectIdentifier) {
        if let connection, ObjectIdentifier(connection) == id { self.connection = nil }
    }
}

/// Lets the reply, the error handler and the timeout race; only the first one resumes.
private final class ResumeOnce: Sendable {
    private let continuation: OSAllocatedUnfairLock<CheckedContinuation<Data, any Error>?>

    init(_ continuation: CheckedContinuation<Data, any Error>) {
        self.continuation = OSAllocatedUnfairLock(initialState: continuation)
    }

    func resume(returning data: Data) {
        take()?.resume(returning: data)
    }

    func resume(throwing error: any Error) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<Data, any Error>? {
        continuation.withLock { pending in
            defer { pending = nil }
            return pending
        }
    }
}
#endif
