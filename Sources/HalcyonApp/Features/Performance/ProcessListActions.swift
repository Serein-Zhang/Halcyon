import AppKit
import Darwin
import HalcyonPlatform

struct ProcessQuitConfirmation: Identifiable {
    let id: ProcessIdentity
    let sample: ProcessSample
    let application: DailyQuittableApplication

    var name: String { application.name }
}

@MainActor
enum ProcessListActions {
    static func confirmation(for sample: ProcessSample) -> ProcessQuitConfirmation? {
        guard let identity = sample.identity,
            let (_, application) = eligibleApplication(for: sample)
        else { return nil }
        return ProcessQuitConfirmation(id: identity, sample: sample, application: application)
    }

    static func requestQuit(_ confirmation: ProcessQuitConfirmation) async -> String {
        guard let (_, live) = eligibleApplication(for: confirmation.sample),
            live.id == confirmation.application.id,
            live.bundleIdentifier == confirmation.application.bundleIdentifier,
            live.launchDate == confirmation.application.launchDate
        else { return String(localized: "进程已变化，未执行操作。") }

        do {
            let results = try await ApplicationQuitter.quitApplications([confirmation.application])
            switch results.first?.outcome {
            case .quit: return String(localized: "应用已退出。")
            case .stillRunning: return String(localized: "已请求退出，应用仍在运行。请检查它是否需要保存。")
            case .refused: return String(localized: "系统未能发送退出请求。")
            case nil: return String(localized: "进程已变化，未执行操作。")
            }
        } catch {
            return String(localized: "无法确认应用是否已退出。")
        }
    }

    static func reveal(_ sample: ProcessSample) -> Bool {
        guard let (running, _) = eligibleApplication(for: sample),
            let url = running.bundleURL
        else { return false }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    static func showActivityMonitor(for sample: ProcessSample) async -> Bool {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor"),
            eligibleApplication(for: sample) != nil
        else { return false }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // Activity Monitor has no public API to select a specific process. The caller shows its PID.
        return (try? await workspace.openApplication(at: url, configuration: configuration)) != nil
    }

    private static func eligibleApplication(for sample: ProcessSample)
        -> (NSRunningApplication, DailyQuittableApplication)?
    {
        let owner = getuid()
        guard owner != 0,
            sample.pid > 1, sample.pid != getpid(), sample.ownerUID == owner,
            let identity = sample.identity, identity.pid == sample.pid,
            let before = DarwinProcessReader.metadata(for: sample.pid),
            before.identity == identity, before.ownerUID == owner, before.effectiveUID == owner,
            let running = NSRunningApplication(processIdentifier: sample.pid),
            let eligible = DailyQuittableApplications.filteredCandidates(
                [DailyQuittableApplications.candidate(for: running)],
                currentBundleIdentifier: Bundle.main.bundleIdentifier).first,
            let after = DarwinProcessReader.metadata(for: sample.pid),
            after.identity == identity, after.ownerUID == owner, after.effectiveUID == owner
        else { return nil }
        return (running, eligible)
    }
}
