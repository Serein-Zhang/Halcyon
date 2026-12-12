import Foundation
import HalcyonCore

/// The help page's sections in reading order. Each one is a jump target and a search scope.
enum HelpSection: String, CaseIterable, Identifiable, Sendable {
    case basics, modules, questions, shortcuts, contact

    var id: Self { self }

    var title: String {
        switch self {
        case .basics: String(localized: "状态与读数")
        case .modules: String(localized: "模块")
        case .questions: String(localized: "常见问题")
        case .shortcuts: String(localized: "快捷键")
        case .contact: String(localized: "反馈与关于")
        }
    }

    var symbol: String {
        switch self {
        case .basics: "gauge.with.dots.needle.33percent"
        case .modules: "square.grid.2x2"
        case .questions: "questionmark.bubble"
        case .shortcuts: "command"
        case .contact: "paperplane"
        }
    }
}

/// A page of the help reading area: the start page, then one per section.
enum HelpTopic: String, CaseIterable, Identifiable, Sendable {
    case start, basics, modules, questions, shortcuts, contact

    var id: Self { self }

    init(_ section: HelpSection) {
        switch section {
        case .basics: self = .basics
        case .modules: self = .modules
        case .questions: self = .questions
        case .shortcuts: self = .shortcuts
        case .contact: self = .contact
        }
    }

    var section: HelpSection? {
        switch self {
        case .start: nil
        case .basics: .basics
        case .modules: .modules
        case .questions: .questions
        case .shortcuts: .shortcuts
        case .contact: .contact
        }
    }

    var title: String {
        switch self {
        case .start: String(localized: "开始")
        case .basics, .modules, .questions, .shortcuts, .contact: section!.title
        }
    }

    var symbol: String {
        switch self {
        case .start: "flag"
        case .basics, .modules, .questions, .shortcuts, .contact: section!.symbol
        }
    }

    var lead: String {
        switch self {
        case .start: String(localized: "第一次使用，或想快速找到常做的事，从这里开始。")
        case .basics: String(localized: "状态词和读数从哪里来，读不到时为什么显示「—」。")
        case .modules: String(localized: "每个页面的用途。点按打开对应页面；已关闭的模块可在设置中打开。")
        case .questions: String(localized: "按主题分组，点按问题展开回答。")
        case .shortcuts: String(localized: "菜单命令、页面切换与全局快捷键；全局快捷键显示你在设置中录制的组合。")
        case .contact: String(localized: "反馈问题、获取新版本、查看源代码与隐私说明。")
        }
    }
}

/// A guided action from the help start page.
struct HelpStartStep: Identifiable, Sendable {
    enum Destination: Equatable, Sendable {
        case page(SidebarPage)
        case settings(SettingsCategory)
    }

    let id: String
    let title: String
    let detail: String
    let actionTitle: String
    let destination: Destination
}

/// What a state word means and which signals raise it. The thresholds restate
/// `StatusWordCalculator`; change both together.
struct HelpStatusWord: Identifiable, Sendable {
    let level: StatusWord.Level
    let title: String
    let summary: String
    let signals: [String]

    var id: StatusWord.Level { level }
    var searchText: [String] { [title, summary] + signals }
}

/// One of the quantities the app keeps apart, or the mark that stands for an unknown value.
struct HelpReading: Identifiable, Sendable {
    let id: String
    let symbol: String
    let title: String
    let detail: String

    var searchText: [String] { [title, detail] }
}

/// What a page is for, in a sentence or two.
struct HelpModuleGuide: Identifiable, Sendable {
    let page: SidebarPage
    let summary: String

    var id: SidebarPage { page }
    var searchText: [String] { [page.title, summary] }
}

/// A question with its answer paragraphs and, where it helps, one follow-up action.
struct HelpQuestion: Identifiable, Sendable {
    enum Topic: CaseIterable, Sendable {
        case readings, fans, sweep, everyday, privacy

        var title: String {
            switch self {
            case .readings: String(localized: "读数")
            case .fans: String(localized: "风扇与后台助手")
            case .sweep: String(localized: "拂尘")
            case .everyday: String(localized: "日常使用")
            case .privacy: String(localized: "隐私与反馈")
            }
        }
    }

    enum Action: Sendable {
        case web(title: String, url: URL)
        case privacy
    }

    let id: String
    let topic: Topic
    let question: String
    let answer: [String]
    var action: Action? = nil

    var searchText: [String] { [topic.title, question] + answer }
}

/// A keyboard shortcut as the menus define it. Combinations list their keys in menu order
/// (⌃ ⌥ ⇧ ⌘, then the key); a row may offer more than one combination, or none when the user
/// records it in Settings.
struct HelpShortcut: Identifiable, Sendable {
    enum Group: CaseIterable, Sendable {
        case pages, window, editing, menuBarItems, global

        var title: String {
            switch self {
            case .pages: String(localized: "页面")
            case .window: String(localized: "窗口与外观")
            case .editing: String(localized: "编辑")
            case .menuBarItems: String(localized: "菜单栏项目")
            case .global: String(localized: "全局快捷键")
            }
        }

        var note: String? {
            switch self {
            case .pages: String(localized: "关闭的模块没有对应的页面快捷键。")
            case .window, .editing: nil
            case .menuBarItems:
                String(localized: "在「设置 › 菜单栏 › 菜单栏项目」列表中使用。")
            case .global:
                String(localized: "默认未设置；在「设置 › 快捷键 › 全局快捷键」中录制。注册后可在其他应用使用，无需辅助功能权限。风扇快捷键仅在折扇开启时生效。")
            }
        }
    }

    let id: String
    let group: Group
    let title: String
    let combinations: [[String]]
    /// A shortcut tied to a module is available only while that module is on.
    var page: SidebarPage? = nil
    /// A global shortcut has no fixed keys; the page shows what the user recorded for it.
    var hotkey: HotkeyAction? = nil

    var searchText: [String] {
        [group.title, title] + combinations.map { $0.joined() }
    }
}

/// A destination in the feedback section: a web page, or the in-app privacy details.
struct HelpLink: Identifiable, Sendable {
    enum Destination: Sendable {
        case web(URL)
        case privacy
    }

    let id: String
    let symbol: String
    let title: String
    let detail: String
    let destination: Destination

    var searchText: [String] { [title, detail] }
}

/// Public addresses the app points to. Each one resolves; the repository is public.
enum HelpLinks {
    static let authorName = "Serein-Zhang"
    static let author = URL(string: "https://github.com/Serein-Zhang")!
    static let repository = URL(string: "https://github.com/Serein-Zhang/Halcyon")!
    static let issues = URL(string: "https://github.com/Serein-Zhang/Halcyon/issues")!
    static let releases = URL(string: "https://github.com/Serein-Zhang/Halcyon/releases")!
}

/// The version and build number from the app's Info.plist. A part that cannot be read shows
/// as "—" rather than a made-up number.
struct AppVersion: Equatable, Sendable {
    let version: String?
    let build: String?

    init(infoDictionary: [String: Any]?) {
        version = Self.value(for: "CFBundleShortVersionString", in: infoDictionary)
        build = Self.value(for: "CFBundleVersion", in: infoDictionary)
    }

    static var current: AppVersion { AppVersion(infoDictionary: Bundle.main.infoDictionary) }

    /// "0.3.0 (4)".
    var display: String {
        switch (version, build) {
        case let (version?, build?): "\(version) (\(build))"
        case let (version?, nil): version
        case let (nil, build?): "\(DisplayFormat.unavailable) (\(build))"
        case (nil, nil): DisplayFormat.unavailable
        }
    }

    private static func value(for key: String, in info: [String: Any]?) -> String? {
        guard let text = (info?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty
        else { return nil }
        return text
    }
}

/// How VoiceOver reads a combination: "Control-Command-S" rather than the glyphs.
enum HelpKeys {
    static func spoken(_ keys: [String]) -> String {
        keys.map { key in
            switch key {
            case "⌘": "Command"
            case "⌥": "Option"
            case "⌃": "Control"
            case "⇧": "Shift"
            case "↑": String(localized: "上箭头")
            case "↓": String(localized: "下箭头")
            case "⌫": String(localized: "删除键")
            case ",": String(localized: "逗号")
            case "?": String(localized: "问号")
            default: key
            }
        }
        .joined(separator: "-")
    }
}

/// Help search: every word of the query has to appear somewhere in an item, ignoring case,
/// width and diacritics, so "rpm" and "ＲＰＭ" find the same answer.
enum HelpSearch {
    static func terms(in query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ terms: [String], in texts: [String]) -> Bool {
        terms.allSatisfy { term in
            texts.contains {
                $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
                    != nil
            }
        }
    }
}

/// The part of the help that answers a query, with page shortcuts limited to modules that are
/// on. With an empty query it is the whole page.
struct HelpResults {
    let isSearching: Bool
    let statusWords: [HelpStatusWord]
    let readings: [HelpReading]
    let modules: [HelpModuleGuide]
    let questions: [HelpQuestion]
    let shortcuts: [HelpShortcut]
    let links: [HelpLink]
    let featuredQuestions: [HelpQuestion]
    let featuredShortcuts: [HelpShortcut]

    init(_ content: HelpContent, query: String, enabledModules: Set<AppModule>) {
        let terms = HelpSearch.terms(in: query)
        isSearching = !terms.isEmpty
        statusWords = content.statusWords.filter { HelpSearch.matches(terms, in: $0.searchText) }
        readings = content.readings.filter { HelpSearch.matches(terms, in: $0.searchText) }
        modules = content.modules.filter { HelpSearch.matches(terms, in: $0.searchText) }
        questions = content.questions.filter { HelpSearch.matches(terms, in: $0.searchText) }
        let filteredShortcuts = content.shortcuts.filter { shortcut in
            let available = shortcut.page?.module.map(enabledModules.contains) ?? true
            return available && HelpSearch.matches(terms, in: shortcut.searchText)
        }
        shortcuts = filteredShortcuts
        links = content.links.filter { HelpSearch.matches(terms, in: $0.searchText) }

        if isSearching {
            featuredQuestions = []
            featuredShortcuts = []
        } else {
            featuredQuestions = content.featuredQuestionIDs.compactMap { id in
                content.questions.first { $0.id == id }
            }
            featuredShortcuts = content.featuredShortcutIDs.compactMap { id in
                filteredShortcuts.first { $0.id == id }
            }
        }
    }

    var isEmpty: Bool { HelpSection.allCases.allSatisfy { !shows($0) } }

    /// How many items answer the query, across every section.
    var count: Int {
        statusWords.count + readings.count + modules.count + questions.count + shortcuts.count
            + links.count
    }

    func count(in section: HelpSection) -> Int {
        switch section {
        case .basics: statusWords.count + readings.count
        case .modules: modules.count
        case .questions: questions.count
        case .shortcuts: shortcuts.count
        case .contact: links.count
        }
    }

    func shows(_ section: HelpSection) -> Bool {
        switch section {
        case .basics: !statusWords.isEmpty || !readings.isEmpty
        case .modules: !modules.isEmpty
        case .questions: !questions.isEmpty
        case .shortcuts: !shortcuts.isEmpty
        case .contact: !links.isEmpty
        }
    }
}

/// Everything the help page says, built once per launch in the app's language. Statements
/// restate the behavior of the code they describe; the source is named beside each group.
struct HelpContent: Sendable {
    let statusWords: [HelpStatusWord]
    let readings: [HelpReading]
    let modules: [HelpModuleGuide]
    let questions: [HelpQuestion]
    let shortcuts: [HelpShortcut]
    let links: [HelpLink]
    /// Each question keeps its number (1, 2, …) while a search hides the others.
    let questionNumbers: [String: Int]
    let startSteps: [HelpStartStep]
    let featuredQuestionIDs: [String]
    let featuredShortcutIDs: [String]

    static let shared = HelpContent()

    init() {
        statusWords = Self.makeStatusWords()
        readings = Self.makeReadings()
        modules = Self.makeModules()
        questions = Self.makeQuestions()
        shortcuts = Self.makeShortcuts()
        links = Self.makeLinks()
        questionNumbers = Dictionary(
            uniqueKeysWithValues: questions.enumerated().map { ($1.id, $0 + 1) })
        startSteps = [
            HelpStartStep(
                id: "start-status",
                title: String(localized: "看懂状态词"),
                detail: String(localized: "概览和菜单栏面板的顶部用一个词概括这台 Mac 的状况，并写明原因。"),
                actionTitle: String(localized: "打开概览"),
                destination: .page(.overview)),
            HelpStartStep(
                id: "start-modules",
                title: String(localized: "选择要用的模块"),
                detail: String(localized: "在「设置 › 模块」中打开或关闭页面；关闭的模块不显示页面，也没有页面快捷键。"),
                actionTitle: String(localized: "模块设置"),
                destination: .settings(.modules)),
            HelpStartStep(
                id: "start-hotkeys",
                title: String(localized: "录制全局快捷键"),
                detail: String(localized: "在「设置 › 快捷键」中为显示主窗口、菜单栏面板和风扇模式录制快捷键，在其他应用里也能用。"),
                actionTitle: String(localized: "快捷键设置"),
                destination: .settings(.hotkeys)),
        ]
        featuredQuestionIDs = [
            "fans-helper", "fans-handback", "sweep-restore", "readings-history-export",
            "everyday-menu-bar", "everyday-login",
        ]
        featuredShortcutIDs = [
            "page-help", "page-settings", "window-sidebar", "window-theme",
            "window-minimize-to-menu-bar", "global-showMainWindow", "global-togglePanel",
        ]
    }

    /// `StatusWordCalculator.detect` and its thresholds.
    private static func makeStatusWords() -> [HelpStatusWord] {
        [
            HelpStatusWord(
                level: .clear, title: String(localized: "清晏"),
                summary: String(localized: "一切平稳"),
                signals: [String(localized: "没有检测到需要处理的异常")]),
            HelpStatusWord(
                level: .attention, title: String(localized: "微澜"),
                summary: String(localized: "有信号值得留意"),
                signals: [
                    String(localized: "风扇控制因异常交回系统自动"),
                    String(localized: "系统热压力为轻度"),
                    String(localized: "内存压力为警告"),
                    String(localized: "磁盘剩余空间为 5% 至不足 15%"),
                    String(localized: "处理器占用持续高于 30% 达 5 分钟"),
                    String(localized: "固定芯片温度持续高于 80 °C 达 1 分钟"),
                    String(localized: "系统热压力未知或固定芯片温度暂不可用，且无其他已知异常时显示「微澜」，并说明缺测项"),
                ]),
            HelpStatusWord(
                level: .elevated, title: String(localized: "风起"),
                summary: String(localized: "需要尽快处理"),
                signals: [
                    String(localized: "系统热压力为严重或危急"),
                    String(localized: "风扇控制失败"),
                    String(localized: "内存压力为严重"),
                    String(localized: "磁盘剩余空间低于 5%"),
                    String(localized: "固定芯片温度持续达到 95 °C 达 5 秒"),
                ]),
        ]
    }

    /// The quantities `HardwareSnapshot` keeps apart, and `DisplayFormat.unavailable`.
    private static func makeReadings() -> [HelpReading] {
        [
            HelpReading(
                id: "temperature", symbol: "thermometer.medium", title: String(localized: "主温度"),
                detail: String(localized: "清晏用于监测的温度读数，可在「设置 › 读数与历史」更改来源。它与系统热压力、风扇转速是不同的量。")),
            HelpReading(
                id: "pressure", symbol: "gauge.with.dots.needle.33percent",
                title: String(localized: "系统热压力"),
                detail: String(localized: "macOS 对整机散热状况的判断。它与温度、风扇转速是不同的量，三者分开显示。")),
            HelpReading(
                id: "fan", symbol: "fanblades", title: String(localized: "风扇实际转速"),
                detail: String(localized: "每台风扇当前的转速（RPM），来自 SMC；控制器的目标转速可能与它不同。")),
            HelpReading(
                id: "unavailable", symbol: "minus.circle", title: DisplayFormat.unavailable,
                detail: String(localized: "读不到、不可信或还没采样到的值显示为「—」，不会以 0 代替。")),
        ]
    }

    /// One guide per page with a module, in sidebar order, after the overview.
    private static func makeModules() -> [HelpModuleGuide] {
        [
            HelpModuleGuide(
                page: .overview,
                summary: String(localized: "状态词与原因、主温度、关键读数和近 1 分钟的走势。点「自定义」选择要显示的读数和摘要，并调整顺序。")),
            HelpModuleGuide(
                page: .performance,
                summary: String(localized: "查看 CPU 整体占用（0–100%）、逐逻辑核心占用与平均负载，以及内存压力、GPU、磁盘读写和网络速率。")),
            HelpModuleGuide(
                page: .sensors,
                summary: String(localized: "温度传感器按芯片、固态硬盘、电池等分组，SMC 原始键另列。可搜索、收藏、加入菜单栏，在传感器详情里设置独立提醒，并导出 CSV。")),
            HelpModuleGuide(
                page: .batteryPower,
                summary: String(localized: "查看电量、充电状态、剩余时间与电池健康（容量保持率、循环次数和温度），以及整机功耗、适配器输入和电池功率。电池功率为负表示正在放电。")),
            HelpModuleGuide(
                page: .fanControl,
                summary: String(localized: "支持风扇控制的 Mac 可在「风扇模式」卡切换模式，并使用预设、温度曲线和自动规则。没有风扇的 Mac 也可使用「高温辅助」。")),
            HelpModuleGuide(
                page: .sweep,
                summary: String(localized: "分「缓存与残留」「磁盘图谱」「副本比对」「应用负载」四个工作区：清理已知位置的缓存与残留，用方格图逐层查看占用，找出重复文件，或请求正在运行的应用正常退出。清理的项目默认移入废纸篓。")),
            HelpModuleGuide(
                page: .dailyTools,
                summary: String(localized: "保持唤醒、临时隐藏桌面图标和键盘清洁；也可取色、处理剪贴板、锁屏、让显示器睡眠、请求退出应用，或推出外置磁盘与 /Volumes 下的磁盘映像（不含网络共享）。")),
            HelpModuleGuide(
                page: .extensions,
                summary: String(localized: "扩展是你自己编写的可执行程序；启用前需要确认信任并检查代码。它以你的用户权限运行，不是沙盒。可按状态筛选或搜索；同时最多运行 4 个，其余排队等待。制作指南见 docs/development/EXTENSIONS.md。")),
        ]
    }

    /// Sources: `PanelState` and `HelperInstallSheet` (helper), `FanController` and
    /// `HelperDaemon` (hand-back), `FanMode`, `BoostLevel`, `FanCurveGovernor` and
    /// `AutomationRules` (modes), `ThermalAssistController` (thermal assist),
    /// `TelemetrySettingsSections` (temperature and history), the Sweep services (clean-up and
    /// coverage), and PRIVACY.md.
    private static func makeQuestions() -> [HelpQuestion] {
        [
            HelpQuestion(
                id: "readings-unavailable", topic: .readings,
                question: String(localized: "为什么有些读数显示「—」？"),
                answer: [
                    String(localized: "读不到、不可信或还没采样到的值显示为「—」，不会以 0 代替。"),
                    String(localized: "常见原因：刚启动，首次采样还没完成；这台 Mac 没有对应的硬件，例如没有电池，或部分机型读不到 GPU 占用；传感器暂时不可读。"),
                ]),
            HelpQuestion(
                id: "readings-primary-temperature", topic: .readings,
                question: String(localized: "怎样更改主温度来源？"),
                answer: [
                    String(localized: "在「设置 › 读数与历史 › 主温度来源」中选择。默认是「芯片最高温度」，也可选择 CPU 平均温度、CPU 最高温度或所有部位最高温度。温度单位、采样间隔和历史长度也在「设置 › 读数与历史」中设置。"),
                    String(localized: "在「散热」页的「散热概况」可查看所选来源、实际读数来源与传感器键（如有）。更改来源不影响 macOS 自动调速或折扇的风扇曲线。状态词、高温提醒和高温辅助仍使用固定芯片读数。"),
                ]),
            HelpQuestion(
                id: "readings-long-history", topic: .readings,
                question: String(localized: "怎样查看更早的温度历史？"),
                answer: [
                    String(localized: "在「散热」页的主温度图可选择预设时间范围，或输入自定义时长。要在退出清晏后保留汇总读数，请在「设置 › 读数与历史」打开「保存长期历史」；默认关闭。"),
                    String(localized: "长期历史只在本机保存汇总，最多可查看 365 天。单个传感器的原始采样只留在内存，退出后清除。"),
                    String(localized: "关闭后不再写入或显示归档，但不会删除已有文件。要清除，可在同一设置页将已保存的历史移入废纸篓。"),
                ]),
            HelpQuestion(
                id: "readings-history-export", topic: .readings,
                question: String(localized: "怎样把历史读数导出为 CSV？"),
                answer: [
                    String(localized: "在概览的趋势卡片点「导出历史」，或在「散热」页的「导出 CSV」菜单选「历史样本…」，打开「导出历史记录」。同一菜单里的「当前传感器表…」只导出此刻的传感器列表。"),
                    String(localized: "导出范围可选「全部可用」「最近一小时」「最近一天」或「仅归档」，不受图表当前的时间范围限制。内存中的实时采样按原样逐条导出；长期归档是平均值，最近约 24 小时每分钟一条，更早的每小时一条，最多约 365 天。"),
                    String(localized: "每行写明记录类型和汇总间隔（实时采样留空，归档为 60 或 3600 秒），时间为 UTC；读不到的数值留空，不写 0。关闭「保存长期历史」后，已保存的归档仍可导出。"),
                ]),
            HelpQuestion(
                id: "readings-memory", topic: .readings,
                question: String(localized: "性能页的内存读数是怎么分的？"),
                answer: [
                    String(localized: "已用内存包括 App 内存、联动和被压缩内存；已缓存文件可回收，不计入已用。"),
                    String(localized: "「已使用的交换」显示已用的交换空间。macOS 会按需扩展交换文件，因此这里不显示交换空间总量。"),
                ]),
            HelpQuestion(
                id: "readings-performance-order", topic: .readings,
                question: String(localized: "怎样调整性能页指标卡片的顺序？"),
                answer: [
                    String(localized: "拖动卡片即可调整顺序。也可右键卡片选择「上移」「下移」或「恢复默认顺序」；使用 VoiceOver 时，可在「操作」转子中选择「上移」或「下移」。"),
                    String(localized: "调整后的顺序会自动保存；选择「恢复默认顺序」可回到原来的排列。"),
                ]),
            HelpQuestion(
                id: "readings-network-selection", topic: .readings,
                question: String(localized: "怎样选择性能页监测的网络？"),
                answer: [
                    String(localized: "在网络卡片右上角选择「自动选择」「全部物理接口合计」，或在网络接口列表中选择某个接口。「自动选择」是默认选项，会跟随系统当前的主网络；也可指定 Wi‑Fi、以太网等接口，VPN 和虚拟接口列在后面。"),
                    String(localized: "所选接口断开或消失时会显示「未连接」，重新连接后会自动恢复读数。概览页网络卡片和菜单栏网络读数使用同一个选择。"),
                    String(localized: "切换网络选择后，历史读数从切换时起按新选择记录；切换前的历史不会按新选择重新计算。"),
                ]),
            HelpQuestion(
                id: "readings-battery-health", topic: .readings,
                question: String(localized: "容量保持率和系统设置的「最大容量」一样吗？"),
                answer: [
                    String(localized: "容量保持率 = 满充容量 ÷ 设计容量（取自 AppleSmartBattery 的 AppleRawMaxCapacity 与 DesignCapacity），可能与系统设置里的「最大容量」不同。"),
                ]),
            HelpQuestion(
                id: "fans-helper", topic: .fans,
                question: String(localized: "为什么要安装后台助手，并输入一次管理员密码？"),
                answer: [
                    String(localized: "切换风扇模式需要系统级权限。清晏把这一步交给只负责切换风扇模式的后台助手：首次安装时由 macOS 请求一次管理员授权，之后切换模式不再需要密码。日常监测不需要助手。"),
                ]),
            HelpQuestion(
                id: "fans-helper-manage", topic: .fans,
                question: String(localized: "如何更新、重新安装或卸载后台助手？"),
                answer: [
                    String(localized: "首次请求非自动模式时，若尚未安装助手，会提示安装。「折扇 › 风扇模式」卡显示助手状态；到「设置 › 折扇 › 后台助手」管理。助手显示「需要更新」时点「更新…」；助手没有响应时，先到「系统设置 › 通用 › 登录项」确认允许了清晏的后台项目，或点「重新安装…」。"),
                    String(localized: "卸载前会先把风扇交回系统自动，并再次请求管理员授权；之后切换到非自动模式需要重新安装。"),
                ]),
            HelpQuestion(
                id: "fans-handback", topic: .fans,
                question: String(localized: "风扇什么时候会交回系统自动？"),
                answer: [
                    String(localized: "退出清晏、与清晏的连接中断或 Mac 睡眠时，后台助手会把风扇交回系统自动；唤醒后若原连接仍在，会尝试恢复。"),
                    String(localized: "助手每秒检查一次。系统热压力为严重、危急或未知，或芯片温度连续 5 次达到 95 °C 时会交回；当所有目标都达到各自最高转速的 95% 以上时，这两项保护不会降低转速。"),
                    String(localized: "连续 3 次读不到风扇状态、20 秒内未达到允许的目标误差，或稳定后实际转速连续 5 次低于最低转速的 50% 时，也会交回。风扇模式被系统或其他软件改动后会重设一次，若一分钟内再被改动则交回。曲线使用的传感器连续 10 秒不可读时同样会交回。"),
                    String(localized: "芯片温度不可读时无法进行温度保护，助手仍会检查系统热压力和风扇状态。若无法确认已经交回，请重启 Mac。"),
                ]),
            HelpQuestion(
                id: "fans-modes", topic: .fans,
                question: String(localized: "各个风扇模式有什么区别？"),
                answer: [
                    String(localized: "系统自动由 macOS 调节。均衡、强劲和全速分别按每台风扇可用转速范围的 50%、75% 和 100% 计算固定目标；预设和自定义使用你指定的转速。"),
                    String(localized: "曲线依据所选温度传感器计算目标，并对变化做平滑和限速。电源规则随电源变化立即切换；CPU 和温度规则需达到设定阈值和时长。条件结束后恢复你选择的模式；手动切换会暂停当前满足的规则，直到条件结束。"),
                ]),
            HelpQuestion(
                id: "fans-support", topic: .fans,
                question: String(localized: "哪些 Mac 支持风扇控制？"),
                answer: [
                    String(localized: "风扇控制面向一至四台风扇的原生 Apple 芯片 Mac。Mac17,9 已在实机验证，其他符合条件的机型为测试版。Intel Mac、通过 Rosetta 运行、没有风扇或超过四台风扇的机型不能使用折扇的风扇控制。"),
                ]),
            HelpQuestion(
                id: "fans-thermal-assist", topic: .fans,
                question: String(localized: "没有风扇的 Mac 怎样使用高温辅助？"),
                answer: [
                    String(localized: "打开「折扇 › 高温辅助」。可分别打开「高温降载」和「高温调暗」，两项默认关闭，只在本次运行有效；不控制风扇，也不需要风扇后台助手。"),
                    String(localized: "达到触发温度时，降载将你选中的应用调为后台优先级，不暂停应用，也不设功耗上限。调暗只降低可用的内置屏亮度，目标约为 45%；手动或系统的亮度调整优先。"),
                    String(localized: "温度降至比触发值低 5 °C 或更低、温度读数不可用或过期，或关闭功能时，清晏会尝试恢复自己的调整。触发使用固定芯片读数，不随设置中的主温度来源改变。"),
                    String(localized: "降载只恢复选中的进程。降载期间新启动的子进程可能继承后台优先级，不会一并恢复。若仍受影响，请先关闭降载，再完全退出并重新打开相应应用。"),
                ]),
            HelpQuestion(
                id: "sweep-restore", topic: .sweep,
                question: String(localized: "拂尘清理的文件去哪了？还能恢复吗？"),
                answer: [
                    String(localized: "默认移入废纸篓。结果里有「撤销」时，可在拂尘中恢复支持撤销的项目。外置 exFAT 磁盘上移入废纸篓的项目只能在访达废纸篓中恢复，恢复时请保持磁盘连接。"),
                    String(localized: "「直接删除（不可撤销）」不会经过废纸篓，每次都须单独确认。确认界面显示扫描时的项目数量与分配大小，1 分钟内有效。没有扫描过的路径不能直接删除；所在卷没有废纸篓时只报告失败，不会自动改为直接删除。"),
                ]),
            HelpQuestion(
                id: "sweep-workspaces", topic: .sweep,
                question: String(localized: "拂尘的四个工作区有什么区别？"),
                answer: [
                    String(localized: "「缓存与残留」只查看已知位置，列出缓存、日志、开发者垃圾、旧安装包等；「磁盘图谱」扫描启动卷或所选文件夹，用方格图逐层查看占用；「副本比对」按内容比对找出重复文件；「应用负载」列出正在运行的应用及其占用。"),
                    String(localized: "有筛选或搜索时，清理只处理当前筛选结果里已勾选的项目；被筛掉的勾选会保留，不会一并处理。所选项目超过单次上限时分批处理。"),
                    String(localized: "「应用负载」在你确认后只请求所选应用正常退出，不强制结束，也不包括清晏、访达或系统目录下的应用；是否提示保存由各应用决定。退出后会核对状态，逐个显示「已退出」「仍在运行」或「无法确认」。"),
                    String(localized: "「直接删除（不可撤销）」仍须每次单独确认，不对系统保护目录或未扫描过的路径开放。"),
                ]),
            HelpQuestion(
                id: "sweep-app-data", topic: .sweep,
                question: String(localized: "为什么有些应用数据不能清理？"),
                answer: [
                    String(localized: "应用数据目录本身不可选；目录下未受保护的各应用文件夹可逐项选中，但只能移入废纸篓。正在运行的应用及其数据受保护；移除应用数据还可能重置该应用的状态。"),
                ]),
            HelpQuestion(
                id: "sweep-coverage", topic: .sweep,
                question: String(localized: "为什么拂尘的统计和「关于本机」不一样，或者有文件夹读不到？"),
                answer: [
                    String(localized: "拂尘只统计你选择的范围，而且只在同一卷内统计；显示的是分配大小，不等于 APFS 去重后的实际占用。"),
                    String(localized: "没有读取权限的位置会如实记为未读，而不是当成空的。在「设置 › 权限」中点「完全磁盘访问」的「打开系统设置」。若系统设置停在「隐私与安全」，请点「完全磁盘访问权限」。允许后重新打开清晏，可扩大可读范围，但系统保护目录仍只读。"),
                ]),
            HelpQuestion(
                id: "everyday-awake-desktop", topic: .everyday,
                question: String(localized: "保持唤醒和隐藏桌面图标会改变系统设置吗？"),
                answer: [
                    String(localized: "保持唤醒可选「仅系统」或「系统与显示器」，只防止闲置睡眠，不阻止合盖或手动睡眠，也不会点亮已熄灭的显示器。"),
                    String(localized: "隐藏桌面图标会临时关闭「系统设置 › 桌面与程序坞 › 显示项目 › 在桌面上」，支持动态和视频壁纸；不移动文件，也不重启访达。"),
                    String(localized: "结束工具、到时或退出清晏时会尝试恢复原设置；若清晏意外退出，下次打开时会尝试恢复。"),
                    String(localized: "如果你已在系统设置中关闭「在桌面上」，此工具会显示为不可用。"),
                ]),
            HelpQuestion(
                id: "everyday-quick-access", topic: .everyday,
                question: String(localized: "如何从菜单栏或概览管理日常工具？"),
                answer: [
                    String(localized: "菜单栏面板可直接开始或停止保持唤醒。工具生效时，面板会显示当前工具；限时工具还会显示剩余时间。点「停止」可结束当前显示的工具。"),
                    String(localized: "菜单栏面板的「快捷工具」菜单可直接取色、处理剪贴板、启动键盘清洁、锁屏等。退出全部应用或推出全部外置磁盘与 /Volumes 下的磁盘映像（不含网络共享）需要确认，可点「更多工具…」前往日常工具页。"),
                    String(localized: "有工具生效时，概览页会显示提示卡片；可从卡片停止当前工具，或打开日常工具页。"),
                    String(localized: "在「快捷指令」App 中可使用「开始保持唤醒」「停止保持唤醒」和「获取保持唤醒状态」。"),
                    String(localized: "在「设置」中关闭日常工具模块前，清晏会先尝试恢复所有生效中的工具；确认恢复后才会关闭模块。"),
                ]),
            HelpQuestion(
                id: "everyday-instant-actions", topic: .everyday,
                question: String(localized: "屏幕取色、处理剪贴板、退出应用和推出磁盘会怎样操作？"),
                answer: [
                    String(localized: "屏幕取色会打开放大镜；选中颜色后，#RRGGBB 会复制到剪贴板，按 Esc 可取消。"),
                    String(localized: "剪贴板转纯文本会移除格式；识别图片文字会在本机识别剪贴板图片或拷贝的图片文件，不上传；也可清空剪贴板。"),
                    String(localized: "可在操作结果旁或「快捷工具」中撤销最近一次剪贴板改动。撤销备份只保留在内存中，最多 2 分钟；剪贴板出现新内容后不能撤销。标为隐藏或临时的内容不留备份。"),
                    String(localized: "「退出全部应用」只会请求确认列表里的普通应用正常退出，不包括清晏、访达或系统目录下的应用。清晏不会强制退出；是否提示保存由各应用决定。"),
                    String(localized: "将逐个尝试正常推出外置磁盘与 /Volumes 下的磁盘映像；不包括网络共享，也不会强制推出。正在使用的磁盘可能无法推出，结果会逐盘显示。"),
                ]),
            HelpQuestion(
                id: "everyday-permissions", topic: .everyday,
                question: String(localized: "日常工具哪些操作需要系统权限？"),
                answer: [
                    String(localized: "在日常工具页，键盘清洁可选 30 秒、1 分钟、2 分钟、5 分钟，或自定义 10 秒至 10 分钟；菜单栏快捷工具会使用该时长。键盘清洁只屏蔽键盘，鼠标可随时点「停止」，到时自动解除。它需要「辅助功能」和「输入监控」权限；「锁定屏幕」只需要「辅助功能」权限。"),
                    String(localized: "可从日常工具页的权限提示或「设置 › 权限」打开相应系统设置；清晏不会自行请求这些权限。其余工具不需要辅助功能或输入监控权限；所有日常工具都不使用风扇后台助手。"),
                ]),
            HelpQuestion(
                id: "everyday-close", topic: .everyday,
                question: String(localized: "关闭窗口后清晏还在运行吗？"),
                answer: [
                    String(localized: "在。关闭主窗口（红色关闭按钮或 ⌘W）后，清晏会隐藏 Dock 图标，只在菜单栏运行；菜单栏照常显示读数，风扇保持当前模式。"),
                    String(localized: "按 ⌘Q 会执行「收起到菜单栏」，同样不会完全退出。要重新打开主窗口，可点菜单栏面板的「显示主窗口」，或在「文件」菜单选择「显示主窗口」；也可以从 Dock 打开清晏。"),
                    String(localized: "要完全退出清晏，可在「清晏」菜单选择「退出清晏」（无快捷键）、点侧栏或菜单栏面板的「退出清晏」，或从 Dock 菜单选择退出。完全退出时风扇会交回系统自动。"),
                ]),
            HelpQuestion(
                id: "everyday-menu-bar", topic: .everyday,
                question: String(localized: "如何调整菜单栏里显示的读数？"),
                answer: [
                    String(localized: "在「设置 › 菜单栏 › 菜单栏项目」中添加或移除读数。选中一个项目后，按 ⌥↑ 或 ⌥↓ 移动，按 ⌫ 移除。"),
                ]),
            HelpQuestion(
                id: "everyday-login", topic: .everyday,
                question: String(localized: "如何让清晏在登录时自动打开？"),
                answer: [
                    String(localized: "在「设置 › 通用 › 启动」中打开「登录时启动」。如果 macOS 要求批准，按提示到「系统设置 › 通用 › 登录项」中允许清晏。"),
                    String(localized: "同一组里的「登录时仅显示菜单栏」默认打开：登录时清晏只在菜单栏运行，不弹出主窗口。首次引导尚未完成时仍会显示主窗口；自己打开清晏时总会显示主窗口。"),
                    String(localized: "要唤回主窗口，可再次打开清晏、点菜单栏面板的「显示主窗口」、在「文件」菜单选择「显示主窗口」，或在「设置 › 快捷键」为「显示主窗口」录制全局快捷键。"),
                ]),
            HelpQuestion(
                id: "privacy-permissions", topic: .privacy,
                question: String(localized: "清晏什么时候会请求系统权限？"),
                answer: [
                    String(localized: "清晏不会在启动、登录或打开窗口时请求权限。完全磁盘访问、辅助功能和输入监控都是可选的，可在首次引导的「可选权限」一步或「设置 › 权限」中查看状态。只有你点按钮才会打开系统设置，由你决定是否允许；拂尘和日常工具页的权限提示也是如此。"),
                    String(localized: "列表会显示「已允许」「未允许」或「无法判断」。「无法判断」表示没能确认权限状态，不等于未允许。"),
                    String(localized: "通知权限只在你打开提醒时请求。管理风扇后台助手可能需要单独的管理员授权，与这些可选权限无关。"),
                ]),
            HelpQuestion(
                id: "privacy-network", topic: .privacy,
                question: String(localized: "清晏会把我的数据发出本机吗？"),
                answer: [
                    String(localized: "不会。清晏不收集或上传硬件读数或个人资料，也没有分析或广告跟踪。"),
                    String(localized: "清晏只在配置了更新源时检查或下载更新。可在「设置 › 关于 › 更新」中关闭「自动检查更新」；你主动打开的网页链接由浏览器访问。"),
                ],
                action: .privacy),
            HelpQuestion(
                id: "privacy-licenses", topic: .privacy,
                question: String(localized: "在哪里查看开源许可与第三方声明？"),
                answer: [
                    String(localized: "在「设置 › 关于」的「开源许可」点「查看许可…」，可查看清晏的 MIT 许可、第三方索引，以及 Sparkle 与随附组件的许可原文。内容读自应用包内的文件，不联网获取；应用包缺少文件时会说明，并提供 GitHub 上的同名文件链接。"),
                ]),
            HelpQuestion(
                id: "privacy-feedback", topic: .privacy,
                question: String(localized: "如何反馈问题？"),
                answer: [
                    String(localized: "请勿公开敏感信息。"),
                ],
                action: .web(title: String(localized: "打开 GitHub Issues"), url: HelpLinks.issues)),
        ]
    }

    /// `MainMenu`, the menu-bar item list in Settings and global shortcuts (`HotkeyAction`).
    private static func makeShortcuts() -> [HelpShortcut] {
        let pages: [(SidebarPage, String)] = [
            (.overview, "1"), (.performance, "2"), (.sensors, "3"), (.batteryPower, "4"),
            (.fanControl, "5"), (.sweep, "6"), (.dailyTools, "7"), (.extensions, "8"),
        ]
        var shortcuts = pages.map { page, key in
            HelpShortcut(
                id: "page-\(page.rawValue)", group: .pages, title: page.title,
                combinations: [["⌘", key]], page: page)
        }
        shortcuts += [
            HelpShortcut(
                id: "page-help", group: .pages, title: SidebarPage.help.title,
                combinations: [["⌘", "?"]]),
            HelpShortcut(
                id: "page-settings", group: .pages, title: SidebarPage.settings.title,
                combinations: [["⌘", ","]]),
            HelpShortcut(
                id: "window-sidebar", group: .window, title: String(localized: "显示或隐藏侧栏"),
                combinations: [["⌃", "⌘", "S"]]),
            HelpShortcut(
                id: "window-theme", group: .window, title: String(localized: "切换日间 / 夜间主题"),
                combinations: [["⇧", "⌘", "D"]]),
            HelpShortcut(
                id: "window-full-screen", group: .window, title: String(localized: "进入或退出全屏"),
                combinations: [["⌃", "⌘", "F"]]),
            HelpShortcut(
                id: "window-minimize", group: .window, title: String(localized: "最小化"),
                combinations: [["⌘", "M"]]),
            HelpShortcut(
                id: "window-close", group: .window, title: String(localized: "关闭窗口"),
                combinations: [["⌘", "W"]]),
            HelpShortcut(
                id: "window-hide", group: .window, title: String(localized: "隐藏清晏"),
                combinations: [["⌘", "H"]]),
            HelpShortcut(
                id: "window-hide-others", group: .window, title: String(localized: "隐藏其他"),
                combinations: [["⌥", "⌘", "H"]]),
            HelpShortcut(
                id: "window-minimize-to-menu-bar", group: .window,
                title: String(localized: "收起到菜单栏"),
                combinations: [["⌘", "Q"]]),
            HelpShortcut(
                id: "edit-undo", group: .editing, title: String(localized: "撤销"),
                combinations: [["⌘", "Z"]]),
            HelpShortcut(
                id: "edit-redo", group: .editing, title: String(localized: "重做"),
                combinations: [["⇧", "⌘", "Z"]]),
            HelpShortcut(
                id: "edit-cut", group: .editing, title: String(localized: "剪切"),
                combinations: [["⌘", "X"]]),
            HelpShortcut(
                id: "edit-copy", group: .editing, title: String(localized: "复制"),
                combinations: [["⌘", "C"]]),
            HelpShortcut(
                id: "edit-paste", group: .editing, title: String(localized: "粘贴"),
                combinations: [["⌘", "V"]]),
            HelpShortcut(
                id: "edit-select-all", group: .editing, title: String(localized: "全选"),
                combinations: [["⌘", "A"]]),
            HelpShortcut(
                id: "menu-bar-select", group: .menuBarItems, title: String(localized: "选择相邻项目"),
                combinations: [["↑"], ["↓"]]),
            HelpShortcut(
                id: "menu-bar-up", group: .menuBarItems, title: String(localized: "上移选中的项目"),
                combinations: [["⌥", "↑"]]),
            HelpShortcut(
                id: "menu-bar-down", group: .menuBarItems, title: String(localized: "下移选中的项目"),
                combinations: [["⌥", "↓"]]),
            HelpShortcut(
                id: "menu-bar-remove", group: .menuBarItems, title: String(localized: "移除选中的项目"),
                combinations: [["⌫"]]),
        ]
        shortcuts += HotkeyAction.allCases.map {
            HelpShortcut(
            id: "global-\($0.rawValue)", group: .global, title: $0.title, combinations: [],
            page: $0 == .toggleKeepAwake ? .dailyTools : nil, hotkey: $0)
        }
        return shortcuts
    }

    private static func makeLinks() -> [HelpLink] {
        [
            HelpLink(
                id: "issues", symbol: "exclamationmark.bubble", title: String(localized: "反馈问题"),
                detail: String(localized: "在 GitHub Issues 报告问题或提出建议"),
                destination: .web(HelpLinks.issues)),
            HelpLink(
                id: "releases", symbol: "shippingbox", title: String(localized: "发布页"),
                detail: String(localized: "下载新版本，查看每个版本的更新内容"),
                destination: .web(HelpLinks.releases)),
            HelpLink(
                id: "repository", symbol: "chevron.left.forwardslash.chevron.right",
                title: String(localized: "源代码"),
                detail: String(localized: "清晏在 GitHub 上的仓库"),
                destination: .web(HelpLinks.repository)),
            HelpLink(
                id: "privacy", symbol: "hand.raised", title: String(localized: "隐私说明"),
                detail: String(localized: "本机保存的内容，以及清晏何时联网"),
                destination: .privacy),
        ]
    }
}
