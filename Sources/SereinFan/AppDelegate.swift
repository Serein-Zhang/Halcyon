import AppKit
import MistCore
import SwiftUI

private actor Sampler {
    private let monitor = HardwareMonitor()

    func read() -> HardwareSnapshot { monitor.snapshot() }
}

private struct PanelHost: View {
    @ObservedObject var state: PanelState
    let apply: ([Int: Int], String?) -> Void
    let restore: () -> Void
    let quit: () -> Void

    var body: some View {
        MonitorPanel(
            snapshot: state.snapshot,
            controlMessage: state.controlMessage,
            allowsApply: state.allowsApply,
            allowsRestore: state.allowsRestore,
            apply: apply,
            restore: restore,
            quit: quit
        )
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state: PanelState
    private let sampler = Sampler()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem?
    private var samples: Task<Void, Never>?

    init(executable: URL) {
        state = PanelState(client: FanControlClient(executable: executable))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "fanblades", accessibilityDescription: nil)
        item.button?.imagePosition = .imageLeft
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        item.button?.setAccessibilityLabel("听岚 · Mistwhisper")
        item.button?.toolTip = "听岚 · Mistwhisper"
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = NSHostingController(
            rootView: PanelHost(
                state: state,
                apply: { [weak self] speeds, name in self?.confirmApply(speeds, preset: name) },
                restore: { [weak self] in self?.restore() },
                quit: { NSApp.terminate(nil) }
            ))
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification,
            object: nil
        )
        samples = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let snapshot = await sampler.read()
                state.snapshot = snapshot
                updateStatusItem(snapshot)
                await state.refreshControlStatus()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @objc private func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPanel()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !popover.isShown { showPanel() }
        return false
    }

    private func showPanel() {
        guard let button = statusItem?.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func updateStatusItem(_ snapshot: HardwareSnapshot) {
        var readings: [String] = []
        if let temperature = snapshot.temperature {
            readings.append("\(Int(temperature.celsius.rounded()))°")
        }
        if case .available(let fans) = snapshot.fans {
            if !fans.isEmpty, fans.allSatisfy({ $0.rpm != nil }),
                let peak = fans.lazy.compactMap(\.rpm).max()
            {
                readings.append(peak > 0 && peak < 1 ? "<1 RPM" : "\(Int(peak.rounded())) RPM")
            }
        }
        let title = readings.joined(separator: "  ")
        statusItem?.button?.title = title
        statusItem?.button?.toolTip = "听岚 · Mistwhisper — 温度与最高风扇转速"
        statusItem?.button?.setAccessibilityLabel(
            title.isEmpty ? "听岚 · Mistwhisper" : "听岚 · Mistwhisper, \(title)")
    }

    private func confirmApply(_ speeds: [Int: Int], preset: String?) {
        guard state.allowsApply else { return }
        let details = speeds.sorted { $0.key < $1.key }.map { "风扇 \($0.key + 1)：\($0.value) RPM" }
        let alert = NSAlert()
        alert.messageText = "允许听岚接管风扇？"
        alert.informativeText =
            ([preset ?? "手动"] + details + [
                "这会固定本机风扇转速，最长 5 分钟，不是最低转速。可随时选择「交回系统」；热压力升高、睡眠或退出时也会尝试交回。"
            ]).joined(separator: "\n")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "允许并应用")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        state.apply(speeds, preset: preset)
    }

    @objc private func willSleep(_ notification: Notification) { restore() }

    private func restore() {
        state.restore()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let restoration = state.restoreForQuit() else { return .terminateLater }
        Task {
            if let failure = await restoration.value {
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = "无法确认风扇已交回系统"
                alert.informativeText =
                    "\(failure)\n建议重启 Mac，不要继续增加负载。退出听岚不会确认恢复。"
                alert.addButton(withTitle: "保持打开")
                alert.addButton(withTitle: "仍然退出")
                if alert.runModal() != .alertSecondButtonReturn {
                    state.keepOpenAfterFailedQuit()
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
            }
            samples?.cancel()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
