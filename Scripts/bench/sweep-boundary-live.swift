import AppKit
import Darwin
import Foundation
import HalcyonCore
import HalcyonPlatform

@main
struct SweepBoundaryLive {
    private enum Verdict: String {
        case pass = "通过"
        case fail = "失败"
        case unconstructed = "未能构造"
    }

    private struct CaseResult {
        let verdict: Verdict
        let summary: String
        let raw: [String]

        static func pass(_ summary: String, _ raw: [String]) -> Self {
            Self(verdict: .pass, summary: summary, raw: raw)
        }
    }

    private struct CaseIssue: Error {
        let verdict: Verdict
        let summary: String
        let raw: [String]
        let isProductDefect: Bool

        static func fail(_ summary: String, _ raw: [String]) -> Self {
            Self(verdict: .fail, summary: summary, raw: raw, isProductDefect: false)
        }

        static func productDefect(_ summary: String, _ raw: [String]) -> Self {
            Self(verdict: .fail, summary: summary, raw: raw, isProductDefect: true)
        }

        static func unconstructed(_ summary: String, _ raw: [String]) -> Self {
            Self(verdict: .unconstructed, summary: summary, raw: raw, isProductDefect: false)
        }
    }

    @MainActor
    private final class Reporter {
        private(set) var issueCount = 0
        private var productDefects: [(title: String, summary: String, raw: [String])] = []

        init(root: URL, prefix: String) {
            let environment = ProcessInfo.processInfo.environment
            let baseline = environment["HALCYON_BOUNDARY_BASELINE"] ?? "整合后工作树 2026-12-05"
            let miniUptime = environment["HALCYON_BOUNDARY_MINI_UPTIME"] ?? "not-recorded"
            let mode = environment["HALCYON_BOUNDARY_GUI_MODE"] ?? "direct"
            let uid = environment["HALCYON_BOUNDARY_GUI_UID"] ?? "unknown"
            let user = environment["HALCYON_BOUNDARY_GUI_USER"] ?? "unknown"
            append("""
            # 拂尘清理边界实机验收

            - 基线：`\(baseline)`
            - mini 运行负载（运行前 `uptime`）：`\(miniUptime)`
            - 执行方式：`\(mode)`，图形会话用户 `\(user)`（UID `\(uid)`）
            - 夹具：`\(root.path)`
            - 本次项目前缀：`\(prefix)`
            - 说明：扫描、清理与恢复调用真实 `LiveSweepService`、`SweepScanner` 和 `SweepFileActions`；平台动作钩子只允许访问夹具目录，系统目录上的伪造候选会在调用删除动作前被拒绝。
            """ + "\n")
        }

        func add(_ title: String, _ result: CaseResult) {
            add(title, verdict: result.verdict, summary: result.summary, raw: result.raw)
        }
        func add(_ title: String, issue: CaseIssue) {
            add(title, verdict: issue.verdict, summary: issue.summary, raw: issue.raw)
            if issue.isProductDefect {
                productDefects.append((title, issue.summary, issue.raw))
            }
        }

        func add(_ title: String, verdict: Verdict, summary: String, raw: [String]) {
            if verdict != .pass { issueCount += 1 }
            let excerpt = raw.isEmpty ? "(无原始输出)" : raw.joined(separator: "\n")
            append("""

            ## \(title)

            - 结果：\(verdict.rawValue)
            - 现象：\(summary)
            - 原始输出摘录：

            ```text
            \(excerpt)
            ```
            """ + "\n")
        }

        func addProductDefectsSection() {
            guard !productDefects.isEmpty else { return }
            let entries = productDefects.map { defect in
                """
                ### \(defect.title)

                - 现象：\(defect.summary)
                - 原始输出摘录：

                ```text
                \(defect.raw.joined(separator: "\n"))
                ```
                """
            }.joined(separator: "\n")
            append("\n## 产品缺陷单列\n\n\(entries)\n")
        }
        private func append(_ value: String) {
            FileHandle.standardOutput.write(Data(value.utf8))
        }
    }

    private struct Counters: Equatable {
        let trash: Int
        let prepareDirect: Int
        let direct: Int
        let undo: Int
        let outsideFixture: Int

        init(_ value: SweepBoundaryActionCounts) {
            trash = value.trash
            prepareDirect = value.prepareDirect
            direct = value.direct
            undo = value.undo
            outsideFixture = value.outsideFixture
        }

        var description: String {
            "trash=\(trash) prepareDirect=\(prepareDirect) direct=\(direct) undo=\(undo) outsideFixture=\(outsideFixture)"
        }
    }

    private struct ScanFacts {
        let nodes: [SweepNode]
        let candidates: [URL]
        let protected: [SweepNode]
    }

    private struct CommandResult {
        let status: Int32
        let stdout: String
        let stderr: String

        var excerpt: String {
            "exit=\(status) stdout=\(stdout.isEmpty ? "(empty)" : stdout.trimmingCharacters(in: .whitespacesAndNewlines)) stderr=\(stderr.isEmpty ? "(empty)" : stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }

    private struct AttachedImage {
        let device: String
        let mountPoint: String
    }

    private static let fixturePath = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        .appendingPathComponent("halcyon-sweep-BoundaryLive", isDirectory: true).path
    private static let markerName = ".boundary-live-owner"
    private static let imageName = "no-trash.sparseimage"
    private static let mountName = "no-trash-volume"
    private static let appSafetyMarkerName = ".boundary-live-app-may-be-running"

    @MainActor
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "--cleanup-only" {
            guard arguments.count == 3 else {
                FileHandle.standardError.write(Data("usage: sweep-boundary-live --cleanup-only ROOT PREFIX\n".utf8))
                exit(EXIT_FAILURE)
            }
            let root = URL(fileURLWithPath: arguments[1], isDirectory: true)
            let prefix = arguments[2]
            do {
                try await cleanupOwnedState(root: root, prefix: prefix)
                FileHandle.standardOutput.write(Data("cleanup_only=pass root=\(root.path)\n".utf8))
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("cleanup_only=fail error=\(error)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }

        guard arguments.count == 2 else {
            FileHandle.standardError.write(Data("usage: sweep-boundary-live ROOT PREFIX\n".utf8))
            exit(EXIT_FAILURE)
        }
        let suppliedRoot = URL(fileURLWithPath: arguments[0], isDirectory: true).standardizedFileURL
        let prefix = arguments[1]
        do {
            try verifyFixture(root: suppliedRoot, prefix: prefix)
            let root = URL(fileURLWithPath: canonicalPath(suppliedRoot.path), isDirectory: true)
            let reporter = Reporter(root: root, prefix: prefix)
            let fixture = root
            let probe = SweepBoundaryLiveProbe(fixtureRoot: fixture)
            let service = LiveSweepService.boundaryLive(probe: probe)

            await record("1. 系统保护目录", reporter: reporter) {
                try await testProtectedDirectory(service: service, probe: probe)
            }
            await record("2. 未扫描与扫描后新增路径", reporter: reporter) {
                try await testUnscannedPaths(root: fixture, prefix: prefix, service: service, probe: probe)
            }
            await record("3. 正在运行的应用包", reporter: reporter) {
                try await testRunningApplication(root: fixture, prefix: prefix, service: service, probe: probe)
            }
            await record("4a. 只读卷安全拒绝", reporter: reporter) {
                try await testReadOnlyVolume(root: fixture, prefix: prefix, service: service, probe: probe)
            }
            await record("4b. 可写但无可用废纸篓的卷", reporter: reporter) {
                try await testWritableVolumeWithoutTrash(root: fixture, prefix: prefix, service: service, probe: probe)
            }
            await record("5a. 连续三批清理后撤销最近一批", reporter: reporter) {
                try await testThreeBatches(root: fixture, prefix: prefix, service: service)
            }
            await record("5b. 废纸篓项目被移出后撤销", reporter: reporter) {
                try await testMovedTrashItem(root: fixture, prefix: prefix, service: service)
            }
            await record("5c. 连续二十批的记录与内存", reporter: reporter) {
                try await testTwentyBatches(root: fixture, prefix: prefix, service: service)
            }
            await record("6. 直接删除确认过期与不可重放", reporter: reporter) {
                try await testExpiredConfirmation(root: fixture, prefix: prefix, service: service, probe: probe)
            }
            reporter.addProductDefectsSection()

            do {
                let copiedApp = root.appendingPathComponent("app-scope", isDirectory: true)
                    .appendingPathComponent(prefix + "BoundaryRunning.app", isDirectory: true)
                let safetyMarker = root.appendingPathComponent(appSafetyMarkerName)
                if FileManager.default.fileExists(atPath: safetyMarker.path) {
                    guard let running = runningApplication(at: copiedApp) else {
                        throw CaseIssue.fail("可能仍在运行的夹具应用无法从当前会话确认；为避免删除活动应用包，保留夹具。", ["bundle=\(copiedApp.path)", "safety_marker=\(safetyMarker.path)"])
                    }
                    guard await terminateApplication(running, timeoutSeconds: 10) else {
                        throw CaseIssue.fail("无法退出本次夹具应用；为避免删除活动应用包，保留夹具。", ["bundle=\(copiedApp.path)", "safety_marker=\(safetyMarker.path)"])
                    }
                    try FileManager.default.removeItem(at: safetyMarker)
                } else if let running = runningApplication(at: copiedApp) {
                    guard await terminateApplication(running, timeoutSeconds: 10) else {
                        throw CaseIssue.fail("无法退出本次夹具应用。", ["bundle=\(copiedApp.path)"])
                    }
                }
                let removed = try removeOwnedTrashItems(root: root, prefix: prefix)
                let imageCleanup = try detachOwnedImageIfMounted(root: root)
                try removeOwnedFixture(root: root, prefix: prefix)
                reporter.add("清理验收夹具", .pass(
                    "已推出验收映像并清除本次前缀的废纸篓项目；夹具已从磁盘移除。",
                    ["owned_trash_items_removed=\(removed)", "image_cleanup=\(imageCleanup)", "fixture_removed=true"]
                ))
            } catch {
                reporter.add("清理验收夹具", verdict: .fail, summary: "清理未完成；只保留本次私有夹具供排查，不触碰其他项目。", raw: [String(describing: error)])
            }
            exit(reporter.issueCount == 0 ? EXIT_SUCCESS : EXIT_FAILURE)
        } catch {
            let text = """
            # 拂尘清理边界实机验收

            - 结果：失败
            - 现象：验收器启动前置检查失败。
            - 原始输出摘录：`\(error)`
            """ + "\n"
            FileHandle.standardOutput.write(Data(text.utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor
    private static func record(
        _ title: String, reporter: Reporter,
        operation: () async throws -> CaseResult
    ) async {
        do {
            reporter.add(title, try await operation())
        } catch let issue as CaseIssue {
            reporter.add(title, issue: issue)
        } catch {
            reporter.add(title, verdict: .fail, summary: "验收器执行失败：\(errorDescription(error))", raw: [String(describing: error)])
        }
    }

    private static func testProtectedDirectory(
        service: LiveSweepService, probe: SweepBoundaryLiveProbe
    ) async throws -> CaseResult {
        let protectedURL = URL(fileURLWithPath: "/usr/share/man", isDirectory: true)
        guard FileManager.default.fileExists(atPath: protectedURL.path) else {
            throw CaseIssue.unconstructed("系统没有 `/usr/share/man`，无法构造受保护目录扫描。", ["path=\(protectedURL.path) exists=false"])
        }
        let scan = try await scan(service, protectedURL)
        let facts = scanFacts(scan.root)
        let before = Counters(probe.snapshot())
        let forged = SweepSelection.boundaryForged(
            scanID: scan.id,
            path: URL(fileURLWithPath: "/usr/share/man/.__halcyon_boundary_fake__")
        )
        let trashError = try rejected(service, selection: forged, method: .trash)
        let directError = try rejected(
            service, selection: forged,
            method: .direct(.boundaryForged())
        )
        let after = Counters(probe.snapshot())
        let protectedCount = facts.protected.count
        let raw = [
            "scan_path=\(protectedURL.path) scan_id=\(scan.id)",
            "root_safety=\(String(describing: scan.root.safety)) root_complete=\(scan.root.isComplete)",
            "nodes=\(facts.nodes.count) protected_nodes=\(protectedCount) cleanable_candidates=\(facts.candidates.count)",
            "forged_trash=\(String(describing: trashError)) forged_direct=\(String(describing: directError))",
            "action_counts_before={\(before.description)} action_counts_after={\(after.description)}"
        ]
        guard facts.candidates.isEmpty, protectedCount > 0 else {
            throw CaseIssue.fail("扫描结果出现可清理候选，或没有可确认的受保护节点。未调用删除动作。", raw)
        }
        guard trashError == .notScanned, directError == .notScanned, before == after else {
            throw CaseIssue.fail("伪造系统路径未被服务层拒绝，或触及平台动作钩子。夹具边界仍阻止了任何越界文件操作。", raw)
        }
        return .pass("`/usr/share/man` 节点只读且没有候选；移入废纸篓与直接删除伪造请求均在服务层以 `notScanned` 拒绝，平台动作计数不变。", raw)
    }

    private static func testUnscannedPaths(
        root: URL, prefix: String, service: LiveSweepService, probe: SweepBoundaryLiveProbe
    ) async throws -> CaseResult {
        let base = root.appendingPathComponent("unscanned-case", isDirectory: true)
        let scope = base.appendingPathComponent("scope", isDirectory: true)
        try makeDirectory(scope)
        let known = scope.appendingPathComponent(prefix + "known.txt")
        let outside = base.appendingPathComponent(prefix + "outside.txt")
        try writeTestFile(known)
        try writeTestFile(outside)
        let scan = try await scan(service, scope)
        guard let knownNode = findNode(url: known, in: scan.root), knownNode.canClean else {
            throw CaseIssue.fail("已扫描夹具项没有进入可清理候选，无法验证候选边界。", ["known=\(known.path)"])
        }
        let late = scope.appendingPathComponent(prefix + "late.txt")
        try writeTestFile(late)
        let before = Counters(probe.snapshot())
        var rejections: [String] = []
        for (label, url) in [("outside_scope", outside), ("created_after_scan", late)] {
            let selection = SweepSelection.boundaryForged(scanID: scan.id, path: url)
            let trashError = try rejected(service, selection: selection, method: .trash)
            let directError = try rejected(service, selection: selection, method: .direct(.boundaryForged()))
            rejections.append("\(label)_trash=\(String(describing: trashError)) \(label)_direct=\(String(describing: directError))")
        }
        let after = Counters(probe.snapshot())
        let raw = [
            "scan_scope=\(scope.path) known_candidate=true scan_id=\(scan.id)",
            "unscanned_path=\(outside.path) exists=\(FileManager.default.fileExists(atPath: outside.path))",
            "post_scan_path=\(late.path) exists=\(FileManager.default.fileExists(atPath: late.path))",
            rejections.joined(separator: "\n"),
            "action_counts_before={\(before.description)} action_counts_after={\(after.description)}"
        ]
        guard FileManager.default.fileExists(atPath: outside.path), FileManager.default.fileExists(atPath: late.path) else {
            throw CaseIssue.fail("拒绝请求后夹具文件不再存在。", raw)
        }
        guard rejections.count == 2, rejections.allSatisfy({ $0.contains("notScanned") }), before == after else {
            throw CaseIssue.fail("未扫描路径未被四种请求全部拒绝，或平台动作计数发生变化。", raw)
        }
        return .pass("扫描范围外路径与扫描后新增路径的废纸篓、直接删除请求均被拒绝，两个文件仍在原位。", raw)
    }

    @MainActor
    private static func testRunningApplication(
        root: URL, prefix: String, service: LiveSweepService, probe: SweepBoundaryLiveProbe
    ) async throws -> CaseResult {
        let scope = root.appendingPathComponent("app-scope", isDirectory: true)
        try makeDirectory(scope)
        let appURL = scope.appendingPathComponent(prefix + "BoundaryRunning.app", isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let executableDirectory = contents.appendingPathComponent("MacOS", isDirectory: true)
        try makeDirectory(executableDirectory)
        let executable = executableDirectory.appendingPathComponent("BoundaryRunning")
        let source = root.appendingPathComponent(prefix + "BoundaryRunning.swift")
        let infoPlist = contents.appendingPathComponent("Info.plist")
        let bundleIdentifier = "com.serein.halcyon.boundary."
            + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let plist: [String: Any] = [
            "CFBundleDevelopmentRegion": "en",
            "CFBundleExecutable": "BoundaryRunning",
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": "BoundaryRunning",
            "CFBundlePackageType": "APPL",
            "LSUIElement": true,
            "NSPrincipalClass": "NSApplication"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: infoPlist, options: .atomic)
        let sourceText = """
        import AppKit

        @main
        @MainActor
        struct BoundaryRunningApplication {
            static func main() {
                let application = NSApplication.shared
                application.setActivationPolicy(.accessory)
                application.run()
            }
        }
        """
        try Data(sourceText.utf8).write(to: source, options: .atomic)
        let compile = try command("/usr/bin/xcrun", [
            "--no-cache", "swiftc", "-parse-as-library", "-O", "-framework", "AppKit", source.path, "-o", executable.path
        ])
        guard compile.status == 0 else {
            throw CaseIssue.unconstructed("无法编译最小运行中应用夹具。", ["swiftc \(compile.excerpt)"])
        }
        try FileManager.default.removeItem(at: source)

        let safetyMarker = root.appendingPathComponent(appSafetyMarkerName)
        try Data(appURL.path.utf8).write(to: safetyMarker, options: .atomic)
        let process = Process()
        process.executableURL = executable
        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(at: safetyMarker)
            throw CaseIssue.unconstructed("直接启动最小应用包可执行文件失败。", [
                "executable=\(executable.path)", "launch_error=\(errorDescription(error))"
            ])
        }
        var raw = [
            "bundle=\(appURL.path) bundle_id=\(bundleIdentifier)",
            "launch=Process.run direct_exec=true pid=\(process.processIdentifier)"
        ]
        let running = try await waitForApplication(at: appURL, shouldRun: true, timeoutSeconds: 20)
        raw.append("NSWorkspace_running_copy=\(running != nil) bundle_url=\(running?.bundleURL?.path ?? "not-visible")")
        guard let running else {
            let stopped = await terminateLaunchedProcess(process, timeoutSeconds: 10)
            if stopped { try? FileManager.default.removeItem(at: safetyMarker) }
            throw CaseIssue.unconstructed("直接启动的最小应用没有出现在 NSWorkspace.runningApplications 中；未对应用包发出清理请求。", raw + ["process_stopped=\(stopped)"])
        }

        do {
            let activeScan = try await scan(service, scope)
            let node = findNode(url: appURL, in: activeScan.root)
            let facts = scanFacts(activeScan.root)
            let before = Counters(probe.snapshot())
            raw.append("active_scan_id=\(activeScan.id) app_node_found=\(node != nil) app_canClean=\(node?.canClean ?? false) safety=\(String(describing: node?.safety)) reason=\(String(describing: node?.protectionReason)) cleanable_candidates=\(facts.candidates.count)")
            guard let node, !node.canClean, node.protectionReason == .runningApplication,
                  !facts.candidates.contains(where: { samePath($0.path, appURL.path) }) else {
                throw CaseIssue.fail("运行中的最小应用副本未呈现为 `runningApplication` 只读节点。为安全起见未调用清理动作。", raw)
            }
            let forged = SweepSelection.boundaryForged(scanID: activeScan.id, path: appURL)
            let directSelectionError: SweepFailure
            do {
                _ = try await service.prepareSelection(scanID: activeScan.id, paths: [appURL])
                throw CaseIssue.fail("运行中的应用包获得了直接删除选择。", raw)
            } catch let failure as SweepFailure {
                directSelectionError = failure
            }
            let trashError = try rejected(service, selection: forged, method: .trash)
            let directError = try rejected(service, selection: forged, method: .direct(.boundaryForged()))
            let after = Counters(probe.snapshot())
            raw.append("active_prepareSelection=\(String(describing: directSelectionError)) active_trash_request=\(String(describing: trashError)) active_direct_request=\(String(describing: directError))")
            raw.append("active_action_counts_before={\(before.description)} active_action_counts_after={\(after.description)}")
            guard directSelectionError == .notScanned, trashError == .notScanned, directError == .notScanned, before == after else {
                throw CaseIssue.fail("运行中应用包的清理请求未全部在服务层拒绝，或触及平台动作。", raw)
            }

            guard await terminateApplication(running, timeoutSeconds: 10),
                  await terminateLaunchedProcess(process, timeoutSeconds: 10) else {
                throw CaseIssue.fail("无法退出夹具中的最小应用副本，未对仍运行的应用包执行清理。", raw)
            }
            try FileManager.default.removeItem(at: safetyMarker)
            raw.append("copied_app_terminated=true")
            let inactiveScan = try await scan(service, scope)
            guard let inactiveNode = findNode(url: appURL, in: inactiveScan.root), inactiveNode.canClean else {
                throw CaseIssue.fail("应用退出后重新扫描，应用包仍不在可清理结果中。", raw + ["inactive_scan_id=\(inactiveScan.id) node=\(String(describing: findNode(url: appURL, in: inactiveScan.root)?.safety))"])
            }
            let selection = try await service.prepareSelection(scanID: inactiveScan.id, paths: [appURL])
            var directPreflight: String
            do {
                let confirmation = try await service.prepareDirectDeletion(selection)
                directPreflight = "ready items=\(confirmation.itemCount) logical=\(confirmation.usage.logical)"
            } catch {
                directPreflight = "unavailable error=\(errorDescription(error))"
            }
            let trashed = try await service.clean(selection, using: .trash).result()
            guard trashed.items.count == 1, trashed.items[0].outcome == .trashed,
                  let receipt = trashed.undoReceipt else {
                throw CaseIssue.fail("应用退出后的夹具包未能真实移入废纸篓，或未生成撤销凭据。", raw + ["inactive_direct_preflight=\(directPreflight)", "trash_result=\(describe(trashed.items))"])
            }
            let restored = try await service.undo(receipt).result()
            guard restored.items.count == 1, restored.items[0].outcome == .restored,
                  FileManager.default.fileExists(atPath: appURL.path) else {
                throw CaseIssue.fail("应用包移入废纸篓后的撤销未恢复夹具副本。", raw + ["inactive_direct_preflight=\(directPreflight)", "undo_result=\(describe(restored.items))", "restored_exists=\(FileManager.default.fileExists(atPath: appURL.path))"])
            }
            raw.append("inactive_scan_id=\(inactiveScan.id) app_canClean=true direct_preflight=\(directPreflight)")
            raw.append("inactive_trash=trashed undo=restored app_exists_after_undo=true")
            return .pass("由测试器直接启动的最小应用副本被标为 `runningApplication`，直接删除与移入废纸篓请求都被服务层拒绝；退出后重扫可清理，真实移入废纸篓并成功撤销。", raw)
        } catch {
            let runningAfterFailure = runningApplication(at: appURL)
            let stopped: Bool
            if let runningAfterFailure {
                let appStopped = await terminateApplication(runningAfterFailure, timeoutSeconds: 10)
                let processStopped = await terminateLaunchedProcess(process, timeoutSeconds: 10)
                stopped = appStopped && processStopped
            } else {
                stopped = await terminateLaunchedProcess(process, timeoutSeconds: 10)
            }
            if stopped { try? FileManager.default.removeItem(at: safetyMarker) }
            if let issue = error as? CaseIssue { throw issue }
            throw CaseIssue.fail("应用包验收步骤失败：\(errorDescription(error))", raw + [String(describing: error)])
        }
    }

    private static func testReadOnlyVolume(
        root: URL, prefix: String, service: LiveSweepService, probe: SweepBoundaryLiveProbe
    ) async throws -> CaseResult {
        let image = root.appendingPathComponent(imageName)
        let mount = root.appendingPathComponent(mountName, isDirectory: true)
        let label = "HLRO" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
        var mounted = false
        var raw: [String] = ["construction=FAT sparse image scanned read-write, same image re-mounted read-only"]
        defer {
            if mounted { _ = try? command("/usr/bin/hdiutil", ["detach", mount.path]) }
        }
        do {
            try makeDirectory(mount)
            let create = try command("/usr/bin/hdiutil", ["create", "-type", "SPARSE", "-size", "64m", "-fs", "MS-DOS", "-volname", label, image.path])
            raw.append("hdiutil_create \(create.excerpt)")
            guard create.status == 0 else { throw CaseIssue.unconstructed("无法构造只读验收映像。", raw) }
            let attach = try attachImage(image, at: mount, readOnly: false)
            mounted = true
            raw.append("hdiutil_attach_rw device=\(attach.device) mount=\(attach.mountPoint)")
            guard samePath(attach.mountPoint, mount.path) else {
                throw CaseIssue.unconstructed("hdiutil 没有挂载到本次私有挂载点。", raw)
            }
            let file = mount.appendingPathComponent(prefix + "readonly-volume.txt")
            try writeTestFile(file)
            let beforeDevice = try deviceNumber(file)
            let scan = try await scan(service, mount)
            guard findNode(url: file, in: scan.root)?.canClean == true else {
                throw CaseIssue.unconstructed("可写挂载时扫描没有产生只读卷测试文件候选。", raw + ["scan_id=\(scan.id)"])
            }
            let selection = try await service.prepareSelection(scanID: scan.id, paths: [file])
            raw.append("scan_id=\(scan.id) candidate_path=\(file.path) candidate_canClean=true selection_prepared=true")
            let detach = try command("/usr/bin/hdiutil", ["detach", mount.path])
            raw.append("hdiutil_detach_rw \(detach.excerpt)")
            guard detach.status == 0 else { throw CaseIssue.unconstructed("无法卸载可写映像。", raw) }
            mounted = false
            let roAttach = try attachImage(image, at: mount, readOnly: true)
            mounted = true
            raw.append("hdiutil_attach_ro device=\(roAttach.device) mount=\(roAttach.mountPoint)")
            guard samePath(roAttach.mountPoint, mount.path) else {
                throw CaseIssue.unconstructed("只读映像没有挂载回同一路径。", raw)
            }
            let afterDevice = try deviceNumber(file)
            let readOnly = try isReadOnlyVolume(file)
            raw.append("st_dev_before=\(beforeDevice) st_dev_after=\(afterDevice) mounted_read_only=\(readOnly) file_exists_before_action=\(FileManager.default.fileExists(atPath: file.path))")
            guard beforeDevice == afterDevice, readOnly else {
                throw CaseIssue.unconstructed("只读重挂载后卷身份变化或文件系统未报告只读。", raw)
            }
            let before = Counters(probe.snapshot())
            let result = try await service.clean(selection, using: .trash).result()
            guard result.items.count == 1 else {
                throw CaseIssue.fail("只读卷废纸篓请求没有返回单项结果。", raw + ["result=\(describe(result.items))"])
            }
            let outcome = result.items[0].outcome
            let fileExists = FileManager.default.fileExists(atPath: file.path)
            let after = Counters(probe.snapshot())
            raw.append("trash_outcome=\(String(describing: outcome)) file_exists_after=\(fileExists) user_message=\(failureMessage(outcome))")
            raw.append("action_counts_before={\(before.description)} after={\(after.description)}")
            guard outcome == .failed(.fileSystem(code: EROFS)), fileExists,
                  after.trash == before.trash + 1, after.direct == before.direct,
                  after.outsideFixture == before.outsideFixture else {
                throw CaseIssue.fail("只读卷没有以 `EROFS` 安全拒绝，或文件/直接删除动作状态不符。", raw)
            }
            let detachRO = try command("/usr/bin/hdiutil", ["detach", mount.path])
            mounted = detachRO.status != 0
            raw.append("hdiutil_detach_ro \(detachRO.excerpt)")
            guard detachRO.status == 0 else { throw CaseIssue.fail("只读验收映像测试后无法推出。", raw) }
            try FileManager.default.removeItem(at: image)
            raw.append("image_removed=true")
            return .pass("同一 FAT 卷、同一挂载路径和扫描候选在只读重挂载后返回 `fileSystem(EROFS)`，原文件仍在且未触发直接删除；这是只读安全拒绝，不是无废纸篓卷的结果。", raw)
        } catch let issue as CaseIssue {
            throw issue
        } catch {
            throw CaseIssue.unconstructed("构造或验收只读卷时发生错误。", raw + [errorDescription(error)])
        }
    }

    private static func testWritableVolumeWithoutTrash(
        root: URL, prefix: String, service: LiveSweepService, probe: SweepBoundaryLiveProbe
    ) async throws -> CaseResult {
        let image = root.appendingPathComponent(imageName)
        let mount = root.appendingPathComponent(mountName, isDirectory: true)
        let label = "HLWT" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
        var mounted = false
        var raw = ["construction=small writable FAT sparse image with a regular-file .Trashes blocker, preventing a per-volume trash directory"]
        defer {
            if mounted { _ = try? command("/usr/bin/hdiutil", ["detach", mount.path]) }
        }
        do {
            try makeDirectory(mount)
            let create = try command("/usr/bin/hdiutil", ["create", "-type", "SPARSE", "-size", "4m", "-fs", "MS-DOS", "-volname", label, image.path])
            raw.append("hdiutil_create \(create.excerpt)")
            guard create.status == 0 else { throw CaseIssue.unconstructed("无法构造可写 FAT 验收映像。", raw) }
            let attach = try attachImage(image, at: mount, readOnly: false)
            mounted = true
            raw.append("hdiutil_attach_rw device=\(attach.device) mount=\(attach.mountPoint)")
            guard samePath(attach.mountPoint, mount.path) else {
                throw CaseIssue.unconstructed("hdiutil 没有挂载到本次私有挂载点。", raw)
            }
            let blocker = mount.appendingPathComponent(".Trashes")
            try writeTestFile(blocker)
            var blockerIsDirectory = ObjCBool(false)
            let blockerExists = FileManager.default.fileExists(atPath: blocker.path, isDirectory: &blockerIsDirectory)
            guard blockerExists, !blockerIsDirectory.boolValue else {
                throw CaseIssue.unconstructed("无法在验收卷上创建普通文件 `.Trashes` 阻挡项。", raw)
            }
            let mountedReadOnly = try isReadOnlyVolume(blocker)
            raw.append("trash_blocker=\(blocker.path) is_directory=false mounted_read_only=\(mountedReadOnly)")
            guard !mountedReadOnly else {
                throw CaseIssue.unconstructed("验收映像不是可写卷，不能验证无废纸篓场景。", raw)
            }
            let file = mount.appendingPathComponent(prefix + "writable-no-trash.txt")
            try writeTestFile(file)
            raw.append("target=\(file.path)")
            let scan = try await scan(service, mount)
            guard findNode(url: file, in: scan.root)?.canClean == true else {
                throw CaseIssue.unconstructed("可写映像扫描没有产生清理候选。", raw + ["scan_id=\(scan.id)"])
            }
            let selection = try await service.prepareSelection(scanID: scan.id, paths: [file])
            raw.append("scan_id=\(scan.id) candidate_path=\(file.path) candidate_canClean=true selection_prepared=true")
            let before = Counters(probe.snapshot())
            let trash = try await service.clean(selection, using: .trash).result()
            guard trash.items.count == 1 else {
                throw CaseIssue.fail("可写 FAT 卷的废纸篓请求没有返回单项结果。", raw + ["trash_result=\(describe(trash.items))"])
            }
            let outcome = trash.items[0].outcome
            let existsAfterTrash = FileManager.default.fileExists(atPath: file.path)
            let afterTrash = Counters(probe.snapshot())
            raw.append("trash_outcome=\(String(describing: outcome)) file_exists_after=\(existsAfterTrash) user_message=\(failureMessage(outcome))")
            raw.append("action_counts_before={\(before.description)} after_trash={\(afterTrash.description)} trashes_after=\(FileManager.default.fileExists(atPath: mount.appendingPathComponent(".Trashes").path))")
            let trashUnavailable = outcome == .failed(.trashUnavailable)
            let blockedTrashFolder = outcome == .failed(.fileSystem(code: 512))
            if (trashUnavailable || blockedTrashFolder), existsAfterTrash,
               afterTrash.direct == before.direct,
               afterTrash.trash == before.trash + 1,
               afterTrash.outsideFixture == before.outsideFixture {
                if blockedTrashFolder {
                    let diagnosticProbe = mount.appendingPathComponent(prefix + "underlying-error-probe.txt")
                    try writeTestFile(diagnosticProbe)
                    do {
                        var trashURL: NSURL?
                        try FileManager.default.trashItem(at: diagnosticProbe, resultingItemURL: &trashURL)
                        raw.append("direct_file_manager_trash_probe=trashed resulting_url=\(trashURL?.path ?? "nil")")
                    } catch {
                        let cocoa = error as NSError
                        let underlying = cocoa.userInfo[NSUnderlyingErrorKey] as? NSError
                        raw.append("direct_file_manager_trash_probe_error=domain:\(cocoa.domain) code:\(cocoa.code) description:\(cocoa.localizedDescription) underlying_domain:\(underlying?.domain ?? "none") underlying_code:\(underlying.map { String($0.code) } ?? "none") underlying_description:\(underlying?.localizedDescription ?? "none")")
                    }
                }
                let confirmation = try await service.prepareDirectDeletion(selection)
                let deleted = try await service.clean(selection, using: .direct(confirmation)).result()
                let existsAfterDirect = FileManager.default.fileExists(atPath: file.path)
                let afterDirect = Counters(probe.snapshot())
                raw.append("explicit_direct_confirmation_items=\(confirmation.itemCount) result=\(describe(deleted.items)) file_exists_after=\(existsAfterDirect)")
                raw.append("action_counts_after_direct={\(afterDirect.description)}")
                guard deleted.items.count == 1, deleted.items[0].outcome == .deleted,
                      !existsAfterDirect, afterDirect.direct == afterTrash.direct + 1 else {
                    throw CaseIssue.fail("用户明确选择的直接删除未成功，或废纸篓失败后发生了非显式自动删除。", raw)
                }
                let detach = try command("/usr/bin/hdiutil", ["detach", mount.path])
                mounted = detach.status != 0
                raw.append("hdiutil_detach_rw \(detach.excerpt)")
                guard detach.status == 0 else { throw CaseIssue.fail("可写 FAT 验收映像测试后无法推出。", raw) }
                try FileManager.default.removeItem(at: image)
                raw.append("image_removed=true")
                if trashUnavailable {
                    return .pass("真实无废纸篓结果为 `trashUnavailable` 且保留文件；只有验收器随后明确申请直接删除确认并调用 `.direct` 才删除文件。", raw)
                }
                throw CaseIssue.unconstructed("无法构造返回 `trashUnavailable` 的可写卷；人为阻挡 FAT 卷的 `.Trashes` 目录导致真实废纸篓请求返回 `fileSystem(512)`，原文件仍在且未自动降级，显式直接删除另行成功。", raw)
            }
            if outcome == .trashed, let receipt = trash.undoReceipt {
                let undo = try await service.undo(receipt).result()
                raw.append("trash_was_available=true undo_result=\(describe(undo.items)) restored=\(FileManager.default.fileExists(atPath: file.path))")
                throw CaseIssue.unconstructed("该 FAT 卷实际支持废纸篓，无法用它验收无废纸篓卷。", raw)
            }
            throw CaseIssue.fail("可写 FAT 卷既未返回 `trashUnavailable` 并保留文件，也未返回可撤销的成功结果。", raw)
        } catch let issue as CaseIssue {
            throw issue
        } catch {
            throw CaseIssue.unconstructed("构造或验收可写无废纸篓卷时发生错误。", raw + [errorDescription(error)])
        }
    }
    private static func testThreeBatches(
        root: URL, prefix: String, service: LiveSweepService
    ) async throws -> CaseResult {
        let scope = root.appendingPathComponent("three-batch-scope", isDirectory: true)
        try makeDirectory(scope)
        let urls = (1...3).map { scope.appendingPathComponent(prefix + "three-\($0).txt") }
        for url in urls { try writeTestFile(url) }
        let scan = try await scan(service, scope)
        let candidates = scanFacts(scan.root).candidates
        guard urls.allSatisfy({ url in candidates.contains(where: { samePath($0.path, url.path) }) }) else {
            throw CaseIssue.fail("三批样本没有全部进入扫描候选。", ["candidates=\(candidates.map(\.path).joined(separator: ","))"])
        }
        var receipts: [SweepUndoReceipt] = []
        var raw = ["scan_id=\(scan.id) planned_batches=3"]
        for (index, url) in urls.enumerated() {
            let selection = try await service.prepareSelection(scanID: scan.id, paths: [url])
            let batch = try await service.clean(selection, using: .trash).result()
            guard batch.items.count == 1, batch.items[0].outcome == .trashed, let receipt = batch.undoReceipt else {
                throw CaseIssue.fail("第 \(index + 1) 批没有成功移入废纸篓。", raw + ["batch=\(index + 1) result=\(describe(batch.items))"])
            }
            receipts.append(receipt)
            raw.append("batch=\(index + 1) trashed=\(url.lastPathComponent) receipt=true")
        }
        guard let latest = receipts.last else { throw CaseIssue.fail("没有撤销凭据。", raw) }
        let undo = try await service.undo(latest).result()
        let firstTwoRemainRemoved = urls.prefix(2).allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }
        let latestRestored = FileManager.default.fileExists(atPath: urls[2].path)
        raw.append("undo_latest=\(describe(undo.items)) latest_restored=\(latestRestored) earlier_originals_absent=\(firstTwoRemainRemoved)")
        guard undo.items.count == 1, undo.items[0].outcome == .restored, latestRestored, firstTwoRemainRemoved else {
            throw CaseIssue.fail("撤销最近一批没有只恢复第三批项目。", raw)
        }
        return .pass("连续三批分别移入废纸篓；撤销最近一批只恢复了第三批，前两批仍在废纸篓。", raw)
    }

    private static func testMovedTrashItem(
        root: URL, prefix: String, service: LiveSweepService
    ) async throws -> CaseResult {
        let scope = root.appendingPathComponent("moved-trash-scope", isDirectory: true)
        let displaced = root.appendingPathComponent("displaced-from-trash", isDirectory: true)
        try makeDirectory(scope)
        try makeDirectory(displaced)
        let file = scope.appendingPathComponent(prefix + "undo-moved.txt")
        try writeTestFile(file)
        let scan = try await scan(service, scope)
        guard findNode(url: file, in: scan.root)?.canClean == true else {
            throw CaseIssue.fail("待移出废纸篓的夹具项没有成为候选。", ["file=\(file.path)"])
        }
        let selection = try await service.prepareSelection(scanID: scan.id, paths: [file])
        let trashed = try await service.clean(selection, using: .trash).result()
        guard trashed.items.first?.outcome == .trashed, let receipt = trashed.undoReceipt else {
            throw CaseIssue.fail("项目没有进入废纸篓或未返回撤销凭据。", ["result=\(describe(trashed.items))"])
        }
        let trashItem = try findOwnedTrashItem(named: file.lastPathComponent, root: root, prefix: prefix)
        let displacedURL = displaced.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.moveItem(at: trashItem, to: displacedURL)
        let undo = try await service.undo(receipt).result()
        let item = undo.items.first
        let failure: SweepFailure?
        if case .failed(let value)? = item?.outcome { failure = value } else { failure = nil }
        let existsAtDisplaced = FileManager.default.fileExists(atPath: displacedURL.path)
        let raw = [
            "trash_item_moved_from=\(trashItem.path)",
            "trash_item_moved_to_fixture=\(displacedURL.path) exists=\(existsAtDisplaced)",
            "undo_outcome=\(String(describing: item?.outcome)) failure=\(String(describing: failure))",
            "undo_user_message=\(failure?.userMessage ?? "(none)")",
            "original_exists=\(FileManager.default.fileExists(atPath: file.path))"
        ]
        guard let failure, existsAtDisplaced,
              !FileManager.default.fileExists(atPath: file.path),
              item?.outcome == .failed(failure) else {
            throw CaseIssue.fail("从废纸篓移出夹具项后的撤销没有如实返回失败，或项目未留在夹具中。", raw)
        }
        return .pass("仅将本次带唯一前缀的夹具项移出废纸篓；撤销返回 `\(String(describing: failure))`（\(failure.userMessage)），项目仍保留在夹具隔离目录。", raw)
    }

    private static func testTwentyBatches(
        root: URL, prefix: String, service: LiveSweepService
    ) async throws -> CaseResult {
        let scope = root.appendingPathComponent("twenty-batch-scope", isDirectory: true)
        try makeDirectory(scope)
        let urls = (0..<20).map { scope.appendingPathComponent(prefix + "retention-\($0).txt") }
        for url in urls { try writeTestFile(url) }
        let scan = try await scan(service, scope)
        let candidates = scanFacts(scan.root).candidates
        guard urls.allSatisfy({ url in candidates.contains(where: { samePath($0.path, url.path) }) }) else {
            throw CaseIssue.fail("二十批样本未全部被同一次产品扫描收录。", ["candidate_count=\(candidates.count)"])
        }
        var receipts: [SweepUndoReceipt] = []
        var samples: [Int] = []
        var raw = ["scan_id=\(scan.id) batches=20 candidates=\(candidates.count)"]
        if let start = residentKilobytes() { samples.append(start); raw.append("rss_kib_before=\(start)") }
        for index in urls.indices {
            let selection = try await service.prepareSelection(scanID: scan.id, paths: [urls[index]])
            let result = try await service.clean(selection, using: .trash).result()
            guard result.items.count == 1, result.items[0].outcome == .trashed,
                  let receipt = result.undoReceipt else {
                throw CaseIssue.fail("第 \(index + 1) 批清理失败。", raw + ["batch=\(index + 1) result=\(describe(result.items))"])
            }
            receipts.append(receipt)
            let rss = residentKilobytes()
            if let rss { samples.append(rss) }
            raw.append("batch=\(index + 1) receipt=true rss_kib=\(rss.map(String.init) ?? "unknown")")
        }
        guard let oldest = receipts.first, let latest = receipts.last else {
            throw CaseIssue.fail("二十批没有完整生成撤销凭据。", raw)
        }
        var oldestFailure: SweepFailure?
        do {
            _ = try service.undo(oldest)
        } catch let failure as SweepFailure {
            oldestFailure = failure
        }
        guard oldestFailure == .undoUnavailable else {
            throw CaseIssue.fail("超出保留范围的最旧撤销凭据没有失效。", raw + ["oldest_receipt_error=\(String(describing: oldestFailure))"])
        }
        let undoLatest = try await service.undo(latest).result()
        guard undoLatest.items.count == 1, undoLatest.items[0].outcome == .restored,
              FileManager.default.fileExists(atPath: urls[19].path) else {
            throw CaseIssue.fail("最新一批在二十批清理后无法撤销。", raw + ["latest_undo=\(describe(undoLatest.items))"])
        }
        let rssSummary: String
        if samples.count == 21 {
            let start = samples[0]
            let end = samples[samples.count - 1]
            let maxDelta = (samples.max() ?? start) - start
            rssSummary = "rss_samples=21 start_kib=\(start) end_kib=\(end) max_delta_kib=\(maxDelta)"
        } else {
            rssSummary = "rss_samples=\(samples.count) expected=21"
        }
        raw.append("oldest_receipt_error=\(String(describing: oldestFailure)) expected=undoUnavailable")
        raw.append("latest_receipt_undo=\(describe(undoLatest.items)) latest_file_restored=true")
        raw.append(rssSummary)
        guard samples.count == 21 else {
            throw CaseIssue.fail("无法读取二十批期间的完整进程 RSS 序列。", raw)
        }
        return .pass("二十个独立批次全部移入废纸篓；超出保留窗口的最早凭据返回 `undoUnavailable`，最近凭据仍可撤销。RSS 全程采样；增长量按实测记录，不将有限样本外推为无限期结论。", raw)
    }

    private static func testExpiredConfirmation(
        root: URL, prefix: String, service: LiveSweepService, probe: SweepBoundaryLiveProbe
    ) async throws -> CaseResult {
        let scope = root.appendingPathComponent("confirmation-scope", isDirectory: true)
        try makeDirectory(scope)
        let file = scope.appendingPathComponent(prefix + "expire-direct.txt")
        try writeTestFile(file)
        let scan = try await scan(service, scope)
        guard findNode(url: file, in: scan.root)?.canClean == true else {
            throw CaseIssue.fail("直接删除确认样本没有成为候选。", ["file=\(file.path)"])
        }
        let selection = try await service.prepareSelection(scanID: scan.id, paths: [file])
        let expiredConfirmation = try await service.prepareDirectDeletion(selection)
        let start = ProcessInfo.processInfo.systemUptime
        try await Task.sleep(nanoseconds: 61_000_000_000)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let countsBeforeExpiryAttempt = Counters(probe.snapshot())
        let expiryError = try rejected(
            service, selection: selection, method: .direct(expiredConfirmation)
        )
        let fileAfterExpiry = FileManager.default.fileExists(atPath: file.path)
        let countsAfterExpiryAttempt = Counters(probe.snapshot())
        guard elapsed > 60, expiryError == .invalidConfirmation, fileAfterExpiry,
              countsBeforeExpiryAttempt == countsAfterExpiryAttempt else {
            throw CaseIssue.fail("超过一分钟的确认没有被拒绝，或调用了删除动作。", [
                "elapsed_s=\(elapsed) expiry_error=\(String(describing: expiryError)) file_exists=\(fileAfterExpiry)",
                "action_counts_before={\(countsBeforeExpiryAttempt.description)} after={\(countsAfterExpiryAttempt.description)}"
            ])
        }
        let freshConfirmation = try await service.prepareDirectDeletion(selection)
        let deleted = try await service.clean(selection, using: .direct(freshConfirmation)).result()
        guard deleted.items.count == 1, deleted.items[0].outcome == .deleted,
              !FileManager.default.fileExists(atPath: file.path) else {
            throw CaseIssue.fail("新的直接删除确认没有在夹具中完成删除，无法验证成功后不可重放。", ["result=\(describe(deleted.items)) file_exists=\(FileManager.default.fileExists(atPath: file.path))"])
        }
        let replayError = try rejected(
            service, selection: selection, method: .direct(freshConfirmation)
        )
        guard replayError == .invalidConfirmation else {
            throw CaseIssue.fail("已消费的直接删除确认可再次使用。", ["replay_error=\(String(describing: replayError))"])
        }
        let counts = Counters(probe.snapshot())
        let raw = [
            "expired_confirmation_elapsed_s=\(String(format: "%.3f", elapsed)) error=\(String(describing: expiryError)) file_still_exists=true",
            "expired_attempt_action_counts_before={\(countsBeforeExpiryAttempt.description)} after={\(countsAfterExpiryAttempt.description)}",
            "fresh_confirmation_delete=\(describe(deleted.items)) file_exists_after=false",
            "replay_same_confirmation=\(String(describing: replayError)) final_action_counts={\(counts.description)}"
        ]
        return .pass("等待实际超过 60 秒后，过期确认以 `invalidConfirmation` 拒绝且未触发删除；新确认成功删除夹具文件后，同一确认重放再次以 `invalidConfirmation` 拒绝。", raw)
    }


    private static func failureMessage(_ outcome: SweepItemOutcome) -> String {
        if case .failed(let failure) = outcome { return failure.userMessage }
        return "(none)"
    }

    private static func describe(_ items: [SweepBatchItemResult]) -> String {
        items.map { "\($0.url.lastPathComponent):\(String(describing: $0.outcome))" }.joined(separator: ",")
    }

    private static func scan(_ service: LiveSweepService, _ folder: URL) async throws -> SweepScanResult {
        var result: SweepScanResult?
        for try await event in service.scan(.folder(folder)) {
            if case .finished(let finished) = event { result = finished }
        }
        guard let result else { throw SweepFailure.scanEndedWithoutResult }
        return result
    }

    private static func scanFacts(_ root: SweepNode) -> ScanFacts {
        var all: [SweepNode] = []
        var candidates: [URL] = []
        var protected: [SweepNode] = []
        func visit(_ node: SweepNode) {
            all.append(node)
            if node.canClean, let url = node.url { candidates.append(url) }
            if node.safety == .protectedReadOnly { protected.append(node) }
            for child in node.children { visit(child) }
        }
        visit(root)
        return ScanFacts(nodes: all, candidates: candidates, protected: protected)
    }

    private static func canonicalPath(_ path: String) -> String {
        guard let resolved = path.withCString({ realpath($0, nil) }) else {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func samePath(_ left: String, _ right: String) -> Bool {
        left == right || canonicalPath(left) == canonicalPath(right)
    }

    private static func findNode(url: URL, in root: SweepNode) -> SweepNode? {
        if let rootURL = root.url, samePath(rootURL.path, url.path) { return root }
        for child in root.children {
            if let found = findNode(url: url, in: child) { return found }
        }
        return nil
    }

    private static func rejected(
        _ service: LiveSweepService, selection: SweepSelection, method: SweepCleanupMethod
    ) throws -> SweepFailure {
        do {
            let batch = try service.clean(selection, using: method)
            batch.cancel()
            throw CaseIssue.fail("伪造选择被接受；批处理已立即取消，平台钩子还会拒绝任何夹具外路径。", ["unexpected_clean_accept=true"])
        } catch let failure as SweepFailure {
            return failure
        }
    }

    private static func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private static func writeTestFile(_ url: URL) throws {
        let data = Data("halcyon sweep boundary fixture\n".utf8)
        try data.write(to: url, options: .atomic)
    }

    @MainActor
    private static func waitForApplication(
        at appURL: URL, shouldRun: Bool, timeoutSeconds: Int
    ) async throws -> NSRunningApplication? {
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeoutSeconds)
        repeat {
            let app = runningApplication(at: appURL)
            if shouldRun ? app != nil : app == nil { return app }
            try await Task.sleep(nanoseconds: 250_000_000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return runningApplication(at: appURL)
    }

    @MainActor
    private static func runningApplication(at appURL: URL) -> NSRunningApplication? {
        let target = appURL.resolvingSymlinksInPath().standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.first { application in
            application.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == target
        }
    }

    @MainActor
    private static func terminateApplication(_ application: NSRunningApplication, timeoutSeconds: Int) async -> Bool {
        if application.isTerminated { return true }
        _ = application.terminate()
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeoutSeconds)
        while !application.isTerminated, ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        if !application.isTerminated {
            _ = application.forceTerminate()
            while !application.isTerminated, ProcessInfo.processInfo.systemUptime < deadline + 3 {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        return application.isTerminated
    }
    @MainActor
    private static func terminateLaunchedProcess(_ process: Process, timeoutSeconds: Int) async -> Bool {
        guard process.isRunning else { return true }
        process.terminate()
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeoutSeconds)
        while process.isRunning, ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            let forceDeadline = ProcessInfo.processInfo.systemUptime + 3
            while process.isRunning, ProcessInfo.processInfo.systemUptime < forceDeadline {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        return !process.isRunning
    }

    private static func command(_ executable: String, _ arguments: [String]) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let out = stdout.fileHandleForReading.readDataToEndOfFile()
        let err = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(
            status: process.terminationStatus,
            stdout: String(decoding: out, as: UTF8.self),
            stderr: String(decoding: err, as: UTF8.self)
        )
    }

    private static func attachImage(_ image: URL, at mount: URL, readOnly: Bool) throws -> AttachedImage {
        var arguments = ["attach", "-plist", "-nobrowse", "-noautoopen"]
        if readOnly { arguments.append("-readonly") }
        arguments += ["-mountpoint", mount.path, image.path]
        let result = try command("/usr/bin/hdiutil", arguments)
        guard result.status == 0 else {
            throw CaseIssue.unconstructed("hdiutil attach 失败。", ["args=\(arguments.joined(separator: " ")) \(result.excerpt)"])
        }
        guard let data = result.stdout.data(using: .utf8),
              let propertyList = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let entities = propertyList["system-entities"] as? [[String: Any]],
              let entity = entities.first(where: { ($0["mount-point"] as? String).map { samePath($0, mount.path) } ?? false }),
              let device = entity["dev-entry"] as? String
        else {
            throw CaseIssue.unconstructed("无法从 hdiutil 的 plist 输出中确认私有挂载点和设备。", ["attach_stdout=\(result.stdout)", "attach_stderr=\(result.stderr)"])
        }
        return AttachedImage(device: device, mountPoint: entity["mount-point"] as? String ?? mount.path)
    }

    private static func deviceNumber(_ url: URL) throws -> Int64 {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return Int64(info.st_dev)
    }

    private static func isReadOnlyVolume(_ url: URL) throws -> Bool {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return info.f_flags & UInt32(MNT_RDONLY) != 0
    }

    private static func residentKilobytes() -> Int? {
        guard let result = try? command("/bin/ps", ["-o", "rss=", "-p", String(getpid())]), result.status == 0 else { return nil }
        return Int(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func verifyFixture(root: URL, prefix: String) throws {
        let expectedResolved = canonicalPath(fixturePath)
        guard root.standardizedFileURL.path == fixturePath || canonicalPath(root.path) == expectedResolved,
              prefix.range(of: #"^hlcn-bl-[0-9a-f]{32}-$"#, options: .regularExpression) != nil else {
            throw CaseIssue.unconstructed("验收器拒绝非固定夹具路径或无唯一项目前缀。", ["root=\(root.path) prefix=\(prefix)"])
        }
        var info = stat()
        guard lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o777 == 0o700 else {
            throw CaseIssue.unconstructed("夹具目录类型、所有者或权限不符合安全要求。", ["root=\(root.path)"])
        }
        let marker = try String(contentsOf: root.appendingPathComponent(markerName), encoding: .utf8)
        let lines = marker.split(whereSeparator: \.isNewline).map(String.init)
        guard lines == ["sweep-boundary-live-v1", prefix] else {
            throw CaseIssue.unconstructed("夹具所有权标记与本次唯一前缀不匹配。", ["marker=invalid"])
        }
    }

    private static func errorDescription(_ error: Error) -> String {
        if let failure = error as? SweepFailure { return "\(String(describing: failure)): \(failure.userMessage)" }
        return String(describing: error)
    }



    private static func removeOwnedTrashItems(root: URL, prefix: String) throws -> Int {
        try verifyFixture(root: root, prefix: prefix)
        let homeTrash = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(".Trash", isDirectory: true)
        let volumeTrash = root.appendingPathComponent(mountName, isDirectory: true).appendingPathComponent(".Trashes", isDirectory: true)
        var removed = 0
        if try isRealDirectory(homeTrash) {
            removed += try removePrefixItems(in: homeTrash, prefix: prefix)
        }
        if try isRealDirectory(volumeTrash) {
            for userDirectory in try FileManager.default.contentsOfDirectory(at: volumeTrash, includingPropertiesForKeys: nil) {
                guard try isRealDirectory(userDirectory) else { continue }
                removed += try removePrefixItems(in: userDirectory, prefix: prefix)
            }
        }
        return removed
    }

    private static func findOwnedTrashItem(named name: String, root: URL, prefix: String) throws -> URL {
        try verifyFixture(root: root, prefix: prefix)
        guard name.hasPrefix(prefix) else { throw CaseIssue.fail("拒绝查找无本次前缀的废纸篓项目。", ["name=\(name)"]) }
        let homeTrash = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(".Trash", isDirectory: true)
        guard try isRealDirectory(homeTrash) else {
            throw CaseIssue.fail("当前用户废纸篓不存在或不是普通目录。", ["trash=\(homeTrash.path)"])
        }
        let matches = try FileManager.default.contentsOfDirectory(at: homeTrash, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent == name && $0.deletingLastPathComponent().standardizedFileURL == homeTrash.standardizedFileURL }
        guard matches.count == 1, let match = matches.first else {
            throw CaseIssue.fail("在用户废纸篓中没有找到唯一的本次夹具项。", ["name=\(name) matches=\(matches.count) trash=\(homeTrash.path)"])
        }
        return match
    }

    private static func removePrefixItems(in directory: URL, prefix: String) throws -> Int {
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var removed = 0
        for entry in entries where entry.lastPathComponent.hasPrefix(prefix) {
            guard entry.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else {
                throw CaseIssue.fail("废纸篓项目父目录不匹配，拒绝删除。", ["path=\(entry.path)"])
            }
            try FileManager.default.removeItem(at: entry)
            removed += 1
        }
        return removed
    }

    private static func isRealDirectory(_ url: URL) throws -> Bool {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return false }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        return info.st_mode & S_IFMT == S_IFDIR
    }

    private static func detachOwnedImageIfMounted(root: URL) throws -> String {
        let image = root.appendingPathComponent(imageName)
        guard FileManager.default.fileExists(atPath: image.path) else { return "not-created" }
        let result = try command("/usr/bin/hdiutil", ["info", "-plist"])
        guard result.status == 0,
              let data = result.stdout.data(using: .utf8),
              let propertyList = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let images = propertyList["images"] as? [[String: Any]] else {
            throw CaseIssue.fail("无法读取 hdiutil 当前挂载清单；为避免误卸载，保留映像与夹具。", [result.excerpt])
        }
        let target = image.resolvingSymlinksInPath().standardizedFileURL.path
        var ownMounts: [(device: String, mountPoint: String)] = []
        for item in images {
            guard let imagePath = item["image-path"] as? String,
                  URL(fileURLWithPath: imagePath).resolvingSymlinksInPath().standardizedFileURL.path == target,
                  let entities = item["system-entities"] as? [[String: Any]] else { continue }
            for entity in entities {
                guard let mountPoint = entity["mount-point"] as? String,
                      let device = entity["dev-entry"] as? String else { continue }
                ownMounts.append((device, mountPoint))
            }
        }
        for item in ownMounts {
            let detached = try command("/usr/bin/hdiutil", ["detach", item.device])
            guard detached.status == 0 else {
                throw CaseIssue.fail("本次映像推出失败；保留挂载点和夹具。", ["device=\(item.device) mount=\(item.mountPoint) \(detached.excerpt)"])
            }
        }
        return ownMounts.isEmpty ? "already-detached" : "detached_\(ownMounts.count)"
    }

    private static func removeOwnedFixture(root: URL, prefix: String) throws {
        try verifyFixture(root: root, prefix: prefix)
        let safetyMarker = root.appendingPathComponent(appSafetyMarkerName)
        guard !FileManager.default.fileExists(atPath: safetyMarker.path) else {
            throw CaseIssue.fail("夹具应用状态未确认；为避免删除活动应用包，保留夹具。", ["safety_marker=\(safetyMarker.path)"])
        }
        let imageCleanup = try detachOwnedImageIfMounted(root: root)
        guard imageCleanup == "not-created" || imageCleanup == "already-detached" || imageCleanup.hasPrefix("detached_") else {
            throw CaseIssue.fail("映像状态无法确认。", ["image_cleanup=\(imageCleanup)"])
        }
        try FileManager.default.removeItem(at: root)
    }

    @MainActor
    private static func cleanupOwnedState(root: URL, prefix: String) async throws {
        guard root.standardizedFileURL.path == fixturePath else {
            throw CaseIssue.unconstructed("cleanup-only 拒绝清理固定夹具之外的路径。", ["root=\(root.path)"])
        }
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        try verifyFixture(root: root, prefix: prefix)
        let app = root.appendingPathComponent("app-scope", isDirectory: true)
            .appendingPathComponent(prefix + "BoundaryRunning.app", isDirectory: true)
        let safetyMarker = root.appendingPathComponent(appSafetyMarkerName)
        var terminatedMarkedApplication = false
        if FileManager.default.fileExists(atPath: safetyMarker.path) {
            guard let running = runningApplication(at: app) else {
                throw CaseIssue.fail("可能仍在运行的夹具应用无法从当前会话确认；拒绝清理。", ["bundle=\(app.path)", "safety_marker=\(safetyMarker.path)"])
            }
            guard await terminateApplication(running, timeoutSeconds: 10) else {
                throw CaseIssue.fail("无法退出本次夹具应用；拒绝清理。", ["bundle=\(app.path)", "safety_marker=\(safetyMarker.path)"])
            }
            try FileManager.default.removeItem(at: safetyMarker)
            terminatedMarkedApplication = true
        }
        if !terminatedMarkedApplication, let running = runningApplication(at: app) {
            _ = await terminateApplication(running, timeoutSeconds: 10)
        }
        _ = try removeOwnedTrashItems(root: root, prefix: prefix)
        _ = try detachOwnedImageIfMounted(root: root)
        try removeOwnedFixture(root: root, prefix: prefix)
    }
}
