import Combine
import Foundation
import MistCore

protocol PanelControlClient: Sendable {
    func status() async -> FanControlStatus
    func apply(_ speeds: [Int: Int]) async throws
    func restore() async throws
}

extension FanControlClient: PanelControlClient {}

@MainActor
final class PanelState: ObservableObject {
    private enum Phase {
        case idle, applying, restoring, quitting
    }

    @Published var snapshot: HardwareSnapshot?
    @Published private(set) var error: String?
    @Published private var status: FanControlStatus = .unavailable("正在检查控制支持…")
    @Published private var phase: Phase = .idle

    private let client: any PanelControlClient
    private var mode = "手动"
    private var applyTask: Task<Void, Never>?
    private var restoration: Task<String?, Never>?
    private var statusRevision: UInt = 0

    init(client: any PanelControlClient) {
        self.client = client
    }

    var isSystemAutomatic: Bool {
        guard phase == .idle, error == nil, case .ready = status else { return false }
        return true
    }

    var allowsApply: Bool {
        guard phase == .idle, case .ready = status else { return false }
        return true
    }

    var allowsRestore: Bool {
        switch phase {
        case .applying: return true
        case .restoring, .quitting: return false
        case .idle:
            switch status {
            case .overriding, .recovering: return true
            case .ready: return error != nil
            case .unavailable: return false
            }
        }
    }

    var controlMessage: String {
        switch phase {
        case .applying: return "正在等待风扇控制确认…"
        case .restoring: return "正在将风扇控制交回系统…"
        case .quitting: return error ?? "正在将风扇控制交回系统…"
        case .idle: break
        }
        if case .recovering(let reason) = status { return reason }
        if let error { return error }
        switch status {
        case .unavailable(let reason), .recovering(let reason): return reason
        case .ready: return "系统自动 · 听岚未接管风扇"
        case .overriding(let remaining):
            let seconds = max(remaining, .zero).components.seconds
            let secondPart = seconds % 60
            let paddedSeconds = secondPart < 10 ? "0\(secondPart)" : "\(secondPart)"
            return "\(mode) · 控制会话 · 客户端期限剩余 \(seconds / 60):\(paddedSeconds)（到期后仍需确认系统接管）"
        }
    }

    func refreshControlStatus() async {
        guard phase == .idle else { return }
        let revision = statusRevision
        let observed = await client.status()
        guard phase == .idle, statusRevision == revision else { return }
        status = observed
    }

    @discardableResult
    func apply(_ speeds: [Int: Int], preset: String?) -> Task<Void, Never>? {
        guard allowsApply else { return nil }
        statusRevision &+= 1
        phase = .applying
        error = nil
        mode = preset ?? "手动"
        let task = Task {
            guard !Task.isCancelled else { return }
            let failure: String?
            do {
                try await client.apply(speeds)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            let observed = await client.status()
            // Restoration can take ownership while either client call is suspended.
            guard !Task.isCancelled else { return }
            status = observed
            error = failure
            applyTask = nil
            phase = .idle
        }
        applyTask = task
        return task
    }

    @discardableResult
    func restore() -> Task<String?, Never>? {
        guard allowsRestore else { return nil }
        phase = .restoring
        return startRestoration()
    }

    func restoreForQuit() -> Task<String?, Never>? {
        guard phase != .quitting else { return nil }
        phase = .quitting
        return restoration ?? startRestoration()
    }

    func keepOpenAfterFailedQuit() {
        guard phase == .quitting, restoration == nil, error != nil else { return }
        phase = .idle
    }

    private func startRestoration() -> Task<String?, Never> {
        statusRevision &+= 1
        error = nil
        // A queued apply may not have reached the client yet; a stop alone would miss it.
        applyTask?.cancel()
        applyTask = nil
        let task = Task {
            let failure: String?
            do {
                try await client.restore()
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            if phase != .quitting || failure != nil {
                status = await client.status()
                error = failure.map { "无法确认系统已接管：\($0)" }
            }
            restoration = nil
            if phase == .restoring { phase = .idle }
            return failure
        }
        restoration = task
        return task
    }
}
