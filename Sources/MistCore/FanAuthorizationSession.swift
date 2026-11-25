import Foundation

/// Owns one authorization until its client is destroyed or a request invalidates it.
/// The lock covers validation, authorization and launch, so invalidation cannot free a
/// reference while another queue is using it.
internal final class FanAuthorizationSession<Reference>: @unchecked Sendable {
    struct Operations {
        let identity: (String) throws -> Data
        let create: () throws -> Reference
        let authorize: (Reference, String, String) throws -> Void
        let destroy: (Reference) -> Void
    }

    private struct Identity: Equatable {
        let path: String
        let codeHash: Data
    }

    private enum Failure: LocalizedError {
        case invalidPath
        case invalidIdentity
        case closing
        case identityChanged

        var errorDescription: String? {
            switch self {
            case .invalidPath: "风扇助手的可执行文件路径无效。"
            case .invalidIdentity: "无法取得听岚可执行文件的签名身份。"
            case .identityChanged: "授权期间听岚可执行文件的签名身份发生变化。"
            case .closing: "听岚正在退出，不能开始新的风扇控制。"
            }
        }
    }

    private let operations: Operations
    private let lock = NSLock()
    private let stateLock = NSLock()
    private var closing = false
    private var cached: (identity: Identity, reference: Reference)?

    init(operations: Operations) {
        self.operations = operations
    }

    deinit {
        lock.lock()
        discardCached()
        lock.unlock()
    }

    func withAuthorization<Result>(
        path: String, prompt: String, check: () throws -> Void,
        launch: (Reference) throws -> Result
    ) throws -> Result {
        lock.lock()
        defer {
            // Coordinate the last unlock with close(); it must either dispose an idle
            // reference itself or leave disposal to this in-flight operation.
            stateLock.lock()
            if closing { discardCached() }
            lock.unlock()
            stateLock.unlock()
        }
        var fresh: Reference?
        do {
            try checkpoint(check)
            guard path.hasPrefix("/"),
                  URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path == path
            else { throw Failure.invalidPath }
            let hash = try operations.identity(path)
            guard !hash.isEmpty else { throw Failure.invalidIdentity }
            let identity = Identity(path: path, codeHash: hash)
            if let cached, cached.identity != identity { discardCached() }
            try checkpoint(check)

            let reference: Reference
            if let cached {
                reference = cached.reference
            } else {
                reference = try operations.create()
                fresh = reference
            }
            try checkpoint(check)
            // A retained reference is not itself proof that macOS still grants the right.
            try operations.authorize(reference, path, prompt)
            try checkpoint(check)
            guard try operations.identity(path) == hash else { throw Failure.identityChanged }
            try checkpoint(check)
            let result = try launch(reference)
            try checkpoint(check)
            stateLock.lock()
            if closing {
                stateLock.unlock()
                throw Failure.closing
            }
            if fresh != nil {
                cached = (identity, reference)
                fresh = nil
            }
            stateLock.unlock()
            return result
        } catch {
            if let fresh { operations.destroy(fresh) }
            discardCached()
            throw error
        }
    }

    func invalidate() {
        lock.lock()
        discardCached()
        lock.unlock()
    }

    /// Never waits for an Authorization Services prompt or a worker launch.
    func close() {
        stateLock.lock()
        closing = true
        if lock.try() {
            discardCached()
            lock.unlock()
        }
        stateLock.unlock()
    }

    private func checkpoint(_ check: () throws -> Void) throws {
        stateLock.lock()
        let isClosing = closing
        stateLock.unlock()
        guard !isClosing else { throw Failure.closing }
        try check()
    }

    // All callers hold the lock, including deinit.
    private func discardCached() {
        if let cached {
            self.cached = nil
            operations.destroy(cached.reference)
        }
    }
}
