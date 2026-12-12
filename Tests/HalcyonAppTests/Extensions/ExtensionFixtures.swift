import Foundation

@testable import HalcyonApp
@testable import HalcyonCore

/// Stable extension records used by the page, trust-sheet, and menu-bar snapshots.
enum ExtensionFixtures {
    private static let root = URL(
        fileURLWithPath: "/tmp/HalcyonExtensionSnapshotFixtures", isDirectory: true)
    private static let snapshotDate = Date(timeIntervalSince1970: 1_796_000_000)

    static func records(in language: SnapshotLanguage) throws -> [ExtensionRecord] {
        let output = try ExtensionOutput.parse(Data(outputJSON(in: language).utf8))
        let invalidIssues = [
            ExtensionValidationIssue(
                "schema", text("清单版本必须是 1。", "The manifest schema must be 1.", in: language)),
            ExtensionValidationIssue(
                "entry", text("入口文件不可执行。", "The entry file is not executable.", in: language)),
        ]

        return [
            ExtensionRecord(
                candidate: candidate("invalid.sample", in: language, issues: invalidIssues),
                state: .invalid(invalidIssues), isIncludedInPanel: false),
            ExtensionRecord(
                candidate: candidate("untrusted.sample", in: language, quarantined: true),
                state: .untrusted, isIncludedInPanel: false),
            ExtensionRecord(
                candidate: candidate("changed.sample", in: language),
                state: .changed, isIncludedInPanel: false),
            ExtensionRecord(
                candidate: candidate("disabled.sample", in: language),
                state: .disabled, isIncludedInPanel: false),
            ExtensionRecord(
                candidate: candidate("running.sample", in: language),
                state: .enabled(.running), isIncludedInPanel: false),
            ExtensionRecord(
                candidate: candidate(
                    "health.sample", in: language, symbol: "halcyon.snapshot.missing-symbol"),
                state: .enabled(.succeeded(output, at: snapshotDate, duration: 2.4)),
                isIncludedInPanel: false,
                activity: ExtensionActivity(nextRunAt: snapshotDate.addingTimeInterval(60))),
            ExtensionRecord(
                candidate: candidate("queued.sample", in: language),
                state: .enabled(.idle),
                isIncludedInPanel: false,
                activity: ExtensionActivity(isQueued: true)),
            ExtensionRecord(
                candidate: candidate("failed.sample", in: language),
                state: .enabled(.failed(
                    text(
                        "退出码 7\n没有访问权限\n任务已停止。",
                        "Exit code 7\nPermission was denied\nThe task stopped.",
                        in: language),
                    at: snapshotDate)),
                isIncludedInPanel: false),
        ]
    }

    /// Two enabled results for the menu bar: one warning summary and one unavailable summary.
    static func panelRecords(in language: SnapshotLanguage) throws -> [ExtensionRecord] {
        let warning = try ExtensionOutput.parse(
            Data(#"{"schema":1,"status":"warn","summary":"58.4 °C","items":[]}"#.utf8))
        let unavailable = try ExtensionOutput.parse(
            Data(#"{"schema":1,"status":"ok","items":[{"type":"value","label":"Status","value":null}]}"#.utf8))
        return [
            ExtensionRecord(
                candidate: candidate("panel-warning.sample", in: language),
                state: .enabled(.succeeded(warning, at: snapshotDate, duration: 1.2)),
                isIncludedInPanel: true),
            ExtensionRecord(
                candidate: candidate("panel-unavailable.sample", in: language),
                state: .enabled(.succeeded(unavailable, at: snapshotDate, duration: 1.8)),
                isIncludedInPanel: true),
        ]
    }

    private static func candidate(
        _ id: String,
        in language: SnapshotLanguage,
        quarantined: Bool = false,
        symbol: String? = nil,
        issues: [ExtensionValidationIssue] = []
    ) -> ExtensionCandidate {
        let directory = root.appendingPathComponent(id, isDirectory: true)
        let manifest = ExtensionManifest(
            schema: 1,
            id: id,
            name: name(for: id, in: language),
            version: "1.4.2",
            description: description(for: id, in: language),
            author: text("清晏示例作者", "Halcyon sample author", in: language),
            entry: "run.swift",
            arguments: [],
            interval: 60,
            timeout: 10,
            readings: true,
            symbol: symbol ?? "puzzlepiece.extension")
        let definition = issues.isEmpty
            ? ExtensionDefinition(
                source: directory,
                directory: directory,
                executable: directory.appendingPathComponent(manifest.entry),
                manifest: manifest,
                fingerprint: String(repeating: "a", count: 64),
                isQuarantined: quarantined)
            : nil
        return ExtensionCandidate(
            source: directory,
            directory: directory,
            declaredID: id,
            definition: definition,
            issues: issues)
    }

    private static func outputJSON(in language: SnapshotLanguage) -> String {
        let temperature = text("芯片温度", "Chip temperature", in: language)
        let unavailable = text("图形负载", "Graphics load", in: language)
        let disk = text("磁盘占用", "Disk usage", in: language)
        let network = text("网络负载", "Network load", in: language)
        let primary = text(
            "温度稳定，磁盘空间充足。", "Temperatures are steady and storage is healthy.",
            in: language)
        let secondary = text(
            "数据每分钟更新一次。", "Readings refresh once a minute.", in: language)
        let action = text("刷新缓存", "Refresh cache", in: language)
        let destructiveAction = text("清理临时数据", "Clear temporary data", in: language)
        let device = text("设备名称", "Device name", in: language)
        let sensor = text("温度探头", "Temperature probe", in: language)
        let queue = text("任务队列", "Task queue", in: language)

        return #"""
            {
              "schema": 1,
              "status": "warn",
              "summary": "58.4 °C",
              "items": [
                {"type":"value","label":"\#(temperature)","value":58.4,"unit":"°C","status":"ok"},
                {"type":"value","label":"\#(unavailable)","value":null,"unit":"%","status":"warn"},
                {"type":"meter","label":"\#(disk)","value":0.72,"detail":"360 / 500 GB","status":"warn"},
                {"type":"meter","label":"\#(network)","value":null,"detail":"\#(text("等待下一次采样", "Waiting for the next sample", in: language))","status":"bad"},
                {"type":"text","text":"\#(primary)","secondary":false},
                {"type":"text","text":"\#(secondary)","secondary":true},
                {"type":"list","rows":[
                  {"label":"\#(device)","value":"Studio Mac","status":"ok"},
                  {"label":"\#(sensor)","value":null,"status":"warn"},
                  {"label":"\#(queue)","value":12,"status":"bad"}
                ]},
                {"type":"action","id":"refresh-cache","title":"\#(action)"},
                {"type":"action","id":"clear-temporary-data","title":"\#(destructiveAction)","destructive":true},
                {"type":"value","label":"\#(text("无效项", "Invalid item", in: language))","value":true}
              ]
            }
            """#
    }

    private static func name(for id: String, in language: SnapshotLanguage) -> String {
        switch id {
        case "invalid.sample": text("格式示例", "Manifest example", in: language)
        case "untrusted.sample": text("网络下载的工具", "Downloaded utility", in: language)
        case "changed.sample": text("已更新的监测器", "Updated monitor", in: language)
        case "disabled.sample": text("磁盘空间观察", "Storage watcher", in: language)
        case "running.sample": text("正在采样的服务", "Service sampler", in: language)
        case "health.sample": text("设备状态速览", "Device status at a glance", in: language)
        case "failed.sample": text("任务队列播报", "Task queue reporter", in: language)
        case "queued.sample": text("备份进度检查", "Backup progress check", in: language)
        case "panel-warning.sample": text("网络巡检", "Network check", in: language)
        case "panel-unavailable.sample": text("温度观察", "Temperature watch", in: language)
        default: id
        }
    }

    private static func description(for id: String, in language: SnapshotLanguage) -> String? {
        switch id {
        case "health.sample":
            text(
                "整理当前温度与磁盘占用，便于快速查看设备状态。",
                "A concise view of temperature and storage health for the workday.",
                in: language)
        case "untrusted.sample":
            text(
                "检查从邮件附件保存的轻量监测程序。",
                "A small monitor saved from an email attachment.",
                in: language)
        case "changed.sample":
            text(
                "观察后台任务完成情况，并提供刷新操作。",
                "Tracks background jobs and provides a refresh action.",
                in: language)
        default:
            nil
        }
    }

    static func text(_ chinese: String, _ english: String, in language: SnapshotLanguage) -> String {
        language == .english ? english : chinese
    }
}
