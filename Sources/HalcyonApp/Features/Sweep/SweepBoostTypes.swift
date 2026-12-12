import Foundation
import HalcyonPlatform

// 「性能加速」工作区的数据契约。测量与筛选见 `SweepBoostCatalog.swift`，
// 退出请求与结果分类见 `SweepBoostQuitter.swift`，状态见 `SweepBoostModel.swift`，
// 界面见 `SweepBoostWorkspace.swift`。

/// 列出的一个可以请求正常退出的用户应用。
///
/// 身份是 PID 加进程启动时间（`ProcessIdentity`）：PID 被别的进程复用后不算同一应用，
/// 选择、确认与结果都按身份对应。
struct SweepBoostApp: Identifiable, Equatable, Sendable {
    let identity: ProcessIdentity
    /// 测量时的读数；`cpuPercent`、`memoryBytes` 读不到时为 nil，界面显示「—」，不按零处理。
    let sample: ProcessSample
    /// 交给 `ApplicationQuitter` 的退出对象；其 PID、包标识与启动时间在发送前会再核对一次。
    let application: DailyQuittableApplication

    var id: ProcessIdentity { identity }
    var name: String { application.name }
    var bundleIdentifier: String? { application.bundleIdentifier }
    var cpuPercent: Double? { sample.cpuPercent }
    var memoryBytes: UInt64? { sample.memoryBytes }
}

/// 列表排序依据。读不到的值始终排在最后。
enum SweepBoostSort: String, CaseIterable, Hashable, Sendable {
    case cpu
    case memory
}

/// 一次测量的结果。
struct SweepBoostSnapshot: Equatable, Sendable {
    /// 已按测量时的排序依据排好。
    let apps: [SweepBoostApp]
    /// 正在运行、但不能在这里退出的常规应用数：系统应用、访达、清晏自身、
    /// 其他用户的应用，以及身份或读数没能核实的应用。
    let excludedApplicationCount: Int
    let measuredAt: Date
}

/// 退出流程结束后读回的进程状态。
enum SweepBoostProcessState: Equatable, Sendable {
    /// 同一 PID 仍是原来的进程。
    case sameProcess
    /// 进程已不存在，系统也不再列出该应用。
    case gone
    /// 该 PID 已被另一个进程使用：原进程已结束。
    case replaced
    /// 读不到进程信息，而系统仍列出该应用，无法判断。
    case unreadable
}

/// 一个应用的退出请求实际发出的情况。
enum SweepBoostRequest: Equatable, Sendable {
    /// 发送前核对发现应用已变化、已退出或不再可操作，没有发送。
    case notSent
    /// 系统接受了正常退出请求。
    case delivered
    /// 系统没能发送退出请求。
    case refused
    /// 发送过程出错（例如被取消），无法确认请求是否送达。
    case unconfirmed
}

/// 呈现给用户的结果；只按读回的进程状态判断是否已退出，不把「已请求」当成功。
enum SweepBoostQuitOutcome: Equatable, Sendable {
    case exited
    /// 请求已送达，应用仍在运行（常见于等待用户保存）。
    case stillRunning
    /// 应用已变化，未执行操作。
    case notSent
    /// 系统没能发送请求，应用仍在运行。
    case failed
    /// 无法确认结果。
    case unknown
}

struct SweepBoostQuitReport: Identifiable, Equatable, Sendable {
    let id: ProcessIdentity
    let name: String
    let outcome: SweepBoostQuitOutcome
}
