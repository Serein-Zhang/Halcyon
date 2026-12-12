import AppKit
import Foundation
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepBoostWorkspace: View {
    @ObservedObject var boost: SweepBoostModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(boost: SweepBoostModel) {
        self.boost = boost
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
            SweepBoostOverviewCard(snapshot: boost.snapshot)

            if let reports = boost.reports {
                SweepBoostResultsCard(reports: reports) {
                    boost.dismissReports()
                }
            }

            SweepBoostListCard(boost: boost)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: boost.phase)
        .onAppear {
            boost.refreshIfStale()
        }
        .onDisappear {
            boost.stopMeasuring()
        }
    }
}

private struct SweepBoostOverviewCard: View {
    let snapshot: SweepBoostSnapshot?

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "实际进程占用"), symbol: "cpu")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text(
                    String(
                        localized:
                            "查看各应用当前的 CPU 和内存占用。你可以选择应用并请求正常退出；清晏不会强制结束应用。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let snapshot {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        Text(
                            String(
                                localized:
                                    "测量于 \(snapshot.measuredAt.formatted(date: .omitted, time: .shortened))"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)

                        Text(String(localized: "列出 \(snapshot.apps.count) 个"))
                            .font(DesignTokens.TypeSize.bodyFont.weight(.semibold).monospacedDigit())
                            .foregroundStyle(DesignTokens.Colors.textPrimary)

                        if snapshot.excludedApplicationCount > 0 {
                            Text(
                                String(
                                    localized:
                                        "另有 \(snapshot.excludedApplicationCount) 个应用不能在这里退出（系统应用、访达、清晏自身等）"))
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private enum SweepBoostReportKind: String, CaseIterable, Identifiable {
    case exited
    case stillRunning
    case notSent
    case failed
    case unknown

    var id: String { rawValue }

    var outcome: SweepBoostQuitOutcome {
        switch self {
        case .exited: .exited
        case .stillRunning: .stillRunning
        case .notSent: .notSent
        case .failed: .failed
        case .unknown: .unknown
        }
    }

    var title: String {
        switch self {
        case .exited: String(localized: "已退出")
        case .stillRunning: String(localized: "仍在运行")
        case .notSent: String(localized: "已变化，未执行")
        case .failed: String(localized: "未能发送退出请求")
        case .unknown: String(localized: "无法确认")
        }
    }

    var color: Color {
        switch self {
        case .exited: DesignTokens.Colors.statusNormal
        case .stillRunning, .unknown: DesignTokens.Colors.statusAttention
        case .notSent: DesignTokens.Colors.textSecondary
        case .failed: DesignTokens.Colors.statusCritical
        }
    }

    var explanation: String? {
        guard self == .stillRunning else { return nil }
        return String(localized: "（可能在等你保存，请切到该应用处理）")
    }
}

private struct SweepBoostReportGroup: Identifiable {
    let kind: SweepBoostReportKind
    let reports: [SweepBoostQuitReport]

    var id: String { kind.id }
}

private struct SweepBoostResultsCard: View {
    let reports: [SweepBoostQuitReport]
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var groups: [SweepBoostReportGroup] {
        SweepBoostReportKind.allCases.compactMap { kind in
            let matchingReports = reports.filter { $0.outcome == kind.outcome }
            guard !matchingReports.isEmpty else { return nil }
            return SweepBoostReportGroup(kind: kind, reports: matchingReports)
        }
    }

    var body: some View {
        DesignCard(hoverable: false) {
            HStack(spacing: DesignTokens.Spacing.x2) {
                CardHeaderRow(String(localized: "退出结果"), symbol: "checkmark.circle")
                Spacer(minLength: DesignTokens.Spacing.x2)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .accessibilityHidden(true)
                }
                .buttonStyle(QuietButtonStyle())
                .help(String(localized: "关闭退出结果"))
                .accessibilityLabel(Text(verbatim: String(localized: "关闭退出结果")))
            }
        } content: {
            if groups.isEmpty {
                EmptyStateView(
                    symbol: "questionmark.circle",
                    title: String(localized: "没有退出结果"),
                    message: String(localized: "没有可显示的退出状态。"))
            } else {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                            SweepBoostStatusBadge(
                                title: String(
                                    localized:
                                        "\(group.kind.title) · \(group.reports.count)"),
                                color: group.kind.color,
                                reduceTransparency: reduceTransparency)

                            if let explanation = group.kind.explanation {
                                Text(explanation)
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                                ForEach(group.reports) { report in
                                    Text(verbatim: report.name)
                                        .font(DesignTokens.TypeSize.bodyFont)
                                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .accessibilityElement(children: .contain)

                        if group.id != groups.last?.id {
                            HairlineDivider()
                        }
                    }
                }
            }
        }
    }
}

private struct SweepBoostStatusBadge: View {
    let title: String
    let color: Color
    let reduceTransparency: Bool

    var body: some View {
        if reduceTransparency {
            HStack(spacing: DesignTokens.Spacing.x2) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(title)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            .padding(.horizontal, DesignTokens.Spacing.x3)
            .padding(.vertical, DesignTokens.Spacing.x1)
            .background(
                DesignTokens.Colors.surfaceRaised,
                in: RoundedRectangle(
                    cornerRadius: DesignTokens.Corner.capsule, style: .continuous))
            .accessibilityElement(children: .combine)
        } else {
            StatusCapsule(title: title, color: color)
        }
    }
}

private struct SweepBoostListCard: View {
    @ObservedObject var boost: SweepBoostModel

    @State private var iconCache: [ProcessIdentity: NSImage] = [:]
    @State private var resolvedIconIdentities: Set<ProcessIdentity> = []

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "可退出的应用"), symbol: "app")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                if boost.phase == .measuring, boost.snapshot != nil {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        BusyIndicator(
                            size: 10,
                            label: String(localized: "正在测量应用占用"))
                            .accessibilityHidden(true)
                        Text(String(localized: "正在测量，暂时保留上次读数。"))
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let snapshot = boost.snapshot {
                    if snapshot.apps.isEmpty {
                        EmptyStateView(
                            symbol: "checkmark.circle",
                            title: String(localized: "没有可以在这里退出的应用"),
                            message: String(localized: "当前没有符合条件的用户应用。"))
                    } else {
                        columnHeadings
                        VStack(spacing: 0) {
                            ForEach(snapshot.apps) { app in
                                VStack(spacing: 0) {
                                    SweepBoostAppRow(
                                        boost: boost,
                                        app: app,
                                        icon: iconCache[app.identity])
                                    if app.identity != snapshot.apps.last?.identity {
                                        HairlineDivider()
                                    }
                                }
                            }
                        }
                    }
                } else {
                    emptyOrLoadingContent
                }
            }
        }
        .onAppear {
            updateIconCache(for: boost.apps)
        }
        .onChange(of: boost.apps.map(\.identity)) { _ in
            updateIconCache(for: boost.apps)
        }
    }

    private var columnHeadings: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Text(String(localized: "应用"))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "CPU"))
                .font(boost.sort == .cpu
                    ? DesignTokens.TypeSize.metadataFont.weight(.semibold)
                    : DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(
                    boost.sort == .cpu
                        ? DesignTokens.Colors.accentText
                        : DesignTokens.Colors.textSecondary)
                .frame(width: SweepBoostAppRow.cpuColumnWidth, alignment: .trailing)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "内存"))
                .font(boost.sort == .memory
                    ? DesignTokens.TypeSize.metadataFont.weight(.semibold)
                    : DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(
                    boost.sort == .memory
                        ? DesignTokens.Colors.accentText
                        : DesignTokens.Colors.textSecondary)
                .frame(width: SweepBoostAppRow.memoryColumnWidth, alignment: .trailing)
                .accessibilityAddTraits(.isHeader)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .padding(.horizontal, DesignTokens.Spacing.x2)
        .padding(.top, DesignTokens.Spacing.x1)
        .padding(.bottom, DesignTokens.Spacing.x2)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var emptyOrLoadingContent: some View {
        switch boost.phase {
        case .measuring:
            HStack(spacing: DesignTokens.Spacing.x3) {
                BusyIndicator(
                    size: 10,
                    label: String(localized: "正在测量各应用的占用…"))
                    .accessibilityHidden(true)
                Text(String(localized: "正在测量各应用的占用…"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
        case .unavailable:
            VStack(spacing: DesignTokens.Spacing.x2) {
                EmptyStateView(
                    symbol: "questionmark.circle",
                    title: String(localized: "读不到进程信息"),
                    message: String(localized: "请重试读取当前应用的进程信息。"))
                Button {
                    _ = boost.refresh()
                } label: {
                    Label(String(localized: "重试"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SoftButtonStyle())
                .fixedSize()
            }
            .frame(maxWidth: .infinity)
        case .idle:
            EmptyStateView(
                symbol: "cpu",
                title: String(localized: "尚未测量"),
                message: String(localized: "打开此页后会自动读取各应用的实际占用。"))
        case .ready:
            EmptyStateView(
                symbol: "questionmark.circle",
                title: String(localized: "读不到进程信息"),
                message: String(localized: "请重试读取当前应用的进程信息。"))
        }
    }

    @MainActor
    private func updateIconCache(for apps: [SweepBoostApp]) {
        let identities = Set(apps.map(\.identity))
        iconCache = iconCache.filter { identities.contains($0.key) }
        resolvedIconIdentities.formIntersection(identities)

        for app in apps where !resolvedIconIdentities.contains(app.identity) {
            resolvedIconIdentities.insert(app.identity)
            guard
                let runningApplication = NSRunningApplication(
                    processIdentifier: app.identity.pid),
                runningApplication.launchDate == app.application.launchDate,
                let icon = runningApplication.icon
            else {
                continue
            }
            iconCache[app.identity] = icon
        }
    }
}

private struct SweepBoostAppRow: View {
    static let cpuColumnWidth: CGFloat = 84
    static let memoryColumnWidth: CGFloat = 112

    @ObservedObject var boost: SweepBoostModel
    let app: SweepBoostApp
    let icon: NSImage?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isSelected: Bool { boost.isSelected(app) }

    private var cpuValue: Double? {
        guard let value = app.cpuPercent, value.isFinite, value >= 0 else { return nil }
        return value
    }

    private var cpuReading: String {
        guard let value = cpuValue else { return String(localized: "—") }
        return "\(value.formatted(.number.precision(.fractionLength(0...1))))%"
    }

    private var memoryReading: String {
        guard let bytes = app.memoryBytes else { return String(localized: "—") }
        return ByteCountFormatter.string(
            fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    private var accessibilityLabel: String {
        let cpu = cpuValue.map {
            "\($0.formatted(.number.precision(.fractionLength(0...1))))%"
        } ?? String(localized: "未知")
        let memory = app.memoryBytes.map {
            ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .memory)
        } ?? String(localized: "未知")
        return String(localized: "\(app.name)，CPU \(cpu)，内存 \(memory)")
    }

    var body: some View {
        Button {
            boost.setSelected(!isSelected, for: app)
        } label: {
            HStack(spacing: DesignTokens.Spacing.x2) {
                selectionMark
                applicationIcon

                Text(verbatim: app.name)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(app.name)
                    .frame(maxWidth: .infinity, alignment: .leading)

                readingCell(cpuReading, isUnknown: cpuValue == nil)
                    .frame(width: Self.cpuColumnWidth, alignment: .trailing)
                readingCell(memoryReading, isUnknown: app.memoryBytes == nil)
                    .frame(width: Self.memoryColumnWidth, alignment: .trailing)
            }
            .padding(.horizontal, DesignTokens.Spacing.x2)
            .padding(.vertical, DesignTokens.Spacing.x2)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .disabled(boost.isQuitting)
        .accessibilityRepresentation {
            Toggle(
                isOn: Binding(
                    get: { boost.isSelected(app) },
                    set: { boost.setSelected($0, for: app) }))
            {
                Text(verbatim: accessibilityLabel)
            }
            .disabled(boost.isQuitting)
        }
        .animation(
            DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
            value: isSelected)
    }

    private var selectionMark: some View {
        ZStack {
            Circle()
                .fill(isSelected ? DesignTokens.Colors.accentFill : DesignTokens.Colors.surface)
            Circle()
                .strokeBorder(
                    isSelected ? DesignTokens.Colors.accentFill : DesignTokens.Colors.hairline,
                    lineWidth: 1)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.primaryButtonForeground)
            }
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var applicationIcon: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "app")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        }
    }

    private func readingCell(_ reading: String, isUnknown: Bool) -> some View {
        Text(verbatim: reading)
            .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(
                isUnknown ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityHidden(true)
    }
}

struct SweepBoostPageActions: View {
    @ObservedObject var boost: SweepBoostModel

    init(boost: SweepBoostModel) {
        self.boost = boost
    }

    private var isMeasuring: Bool { boost.phase == .measuring }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            SegmentedControl(
                String(localized: "排序依据"),
                options: [
                    .init(String(localized: "按 CPU"), value: .cpu),
                    .init(String(localized: "按内存"), value: .memory),
                ],
                selection: $boost.sort
            )
            .frame(height: 30)

            Button {
                _ = boost.refresh()
            } label: {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    if isMeasuring {
                        BusyIndicator(
                            size: 10,
                            label: String(localized: "正在刷新应用占用"))
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .accessibilityHidden(true)
                    }
                    Text(String(localized: "刷新"))
                }
                .frame(height: 22)
            }
            .controlSize(.small)
            .buttonStyle(SoftButtonStyle())
            .disabled(isMeasuring || boost.isQuitting)
        }
        .fixedSize()
    }
}

struct SweepBoostActionBar: View {
    @ObservedObject var boost: SweepBoostModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isConfirmingQuit = false
    @State private var pendingQuit: [SweepBoostApp] = []

    init(boost: SweepBoostModel) {
        self.boost = boost
    }

    private var confirmationMessage: String {
        let joinedNames = pendingQuit.map(\.name).joined(separator: String(localized: "、"))
        return String(
            localized:
                "\(joinedNames)\n\n清晏会像在应用菜单里选「退出」一样请求它们正常退出，不会强制结束。有未保存内容的应用会先询问是否保存，可能不会立即退出，请切到该应用处理。")
    }

    @ViewBuilder
    private var status: some View {
        if boost.isQuitting {
            HStack(spacing: DesignTokens.Spacing.x2) {
                BusyIndicator(
                    size: 10,
                    label: String(localized: "正在请求退出并核对状态…"))
                    .accessibilityHidden(true)
                Text(String(localized: "正在请求退出并核对状态…"))
                    .font(DesignTokens.TypeSize.bodyFont.weight(.semibold).monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(String(localized: "已选 \(boost.selectedApps.count) 个应用"))
                .font(DesignTokens.TypeSize.bodyFont.weight(.semibold).monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Button(String(localized: "取消选择")) {
                boost.clearSelection()
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(boost.isQuitting)

            Button {
                pendingQuit = boost.selectedApps
                guard !pendingQuit.isEmpty else { return }
                isConfirmingQuit = true
            } label: {
                Label(String(localized: "请求退出…"), systemImage: "power")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!boost.canQuitSelection)
        }
    }

    var body: some View {
        if boost.selectedApps.isEmpty, !boost.isQuitting {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignTokens.Spacing.x3) {
                        status
                        Spacer(minLength: DesignTokens.Spacing.x2)
                        actionButtons
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                        status
                        actionButtons
                    }
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.pagePadding)
            .padding(.vertical, DesignTokens.Spacing.x3)
            .frame(maxWidth: DesignTokens.Layout.pageMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .background {
                DesignTokens.Colors.floatingSurface
                    .overlay(alignment: .top) {
                        HairlineDivider()
                    }
                    .shadow(color: DesignTokens.Colors.floatingShadow, radius: 14, x: 0, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: boost.isQuitting)
            .confirmationDialog(
                String(localized: "请求退出 \(pendingQuit.count) 个应用？"),
                isPresented: $isConfirmingQuit,
                titleVisibility: .visible
            ) {
                Button(String(localized: "取消"), role: .cancel) {
                    pendingQuit = []
                }
                .keyboardShortcut(.cancelAction)
                Button(String(localized: "请求退出")) {
                    let confirmed = Set(pendingQuit.map(\.identity))
                    Task { await boost.quitSelected(confirmed: confirmed) }
                }
            } message: {
                Text(confirmationMessage)
            }
            .onChange(of: isConfirmingQuit) { isPresented in
                if !isPresented {
                    pendingQuit = []
                }
            }
        }
    }
}
