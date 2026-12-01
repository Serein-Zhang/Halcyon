# 拂尘与日常工具：后端接入契约

## 当前交付与边界

两模块已恢复侧栏「工具」分组、设置开关与页面路由。视图菜单固定为拂尘 ⌘6、日常工具 ⌘7、帮助 ⌘8；关闭当前模块仍回到概览，`AppModule.sweep` 的 `rawValue` 继续使用 `spaceLens`，现有 `halcyon.settings.module.\(module.rawValue).enabled` 偏好保持兼容。概览不添加无数据卡片。

生产组合根应注入 `LiveSweepService()`；测试或 SwiftUI 环境未显式注入时可用 `UnavailableSweepService` 明确表示不可用。扫描、清理和日常工具均不得伪造成功、空结果、系统状态或演示数据。

## 代码与注入点

- `Sources/HalcyonCore/App/ModuleServices.swift`：通用模块可用性与日常工具协议；拂尘服务契约位于 Core 的 `Sweep/`，对 UI 提供类型别名。
- `Sources/HalcyonPlatform/Sweep/`：文件系统扫描、归属分类和安全清理实现；文件访问与 AppKit 细节留在 Platform。
- `Sources/HalcyonApp/Features/Sweep/SweepView.swift`：页面与 `SweepViewModel`；页面消费服务事件，不自行推断安全性或清理资格。
- `AppDelegate` 在组合根注入服务，SwiftUI 环境键为 `\.sweepService`；测试或未注入时的不可用实现应给出明确错误。

## 拂尘

```swift
package protocol SweepService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    func scan(_ scope: SweepScope) -> AsyncThrowingStream<SweepScanEvent, Error>
    func prepareSelection(scanID: UUID, paths: Set<URL>) async throws -> SweepSelection
    func prepareDirectDeletion(_ selection: SweepSelection) async throws -> SweepConfirmation
    func clean(_ selection: SweepSelection, using method: SweepCleanupMethod) throws -> SweepBatch
    func undo(_ receipt: SweepUndoReceipt) throws -> SweepBatch
}
```

- 页面只在用户主动操作后开始扫描；`.folder(URL)` 使用系统目录选择器，不进入页面即扫描。`availability` 表示能力而不是全盘授权；权限不足须明确呈现，不能返回假空结果。
- `.startupVolume` 优先使用 `/System/Volumes/Data`，不可用时回退 `/`；仅遍历同一 `st_dev`，不重复计入只读系统快照或其它卷。此范围不代表 APFS 物理去重后的占用或启动卷总容量。
- `.progress(SweepScanProgress)` 提供真实 `usage.allocated`、`usage.logical` 与 `items`，不提供百分比；未知值保持未知，不显示为零。成功只发一次 `.finished(SweepScanResult(id:root:coverage:))` 后结束；消费者读到成功终态并正常结束迭代时，已完成扫描索引仍可用于选择。成功终态交付前取消或流提前终止会立即取消 worker、释放 fd 与安全作用域，且不留下可清理候选；失败通过流抛出真实错误。
- `SweepScanCoverage` 必须如实记录权限拒绝、不可读位置与跳过的挂载点。`permissionDenied` 只计真实 `EACCES`/`EPERM`；`isPermissionLimited` 不等价于系统设置开关。
- `SweepNode.ID` 为 `.item(URL)` 或 `.aggregate(parent: URL)`；聚合节点的 `url` 是 nil，不能选择或清理。`usage == nil` 表示未知，`isComplete == false` 时已知大小只是下界。`kind` 区分目录、普通文件、软链、包、聚合和不可用；包递归计量但作为整体展示。
- 展示树按分配量降序；每目录显示前三层、每层最重 20 项，其余放在末尾聚合节点。`itemCount` 含节点自身；未知不显示为 0。超出深度的内容不能整棵删除，用户可主动选择具体目录重新扫描。
- `canClean` 只能使用后端结果，不由 UI 推断。保护、不可读、不完整或不可见的节点不得提供清理操作。选择必须来自最新完成扫描；每次新扫描开始即撤销旧选择与令牌。最多选择 1024 个非重叠路径，空选择、祖先/后代重叠和保护项均拒绝。
- 扫描结果提供 `SweepOwner.identifier/name/applicationURL`；应用名称与 URL 由后端按 owner ID 有界缓存解析，未注册项回退到名称或 ID，共享容器不虚构单一所属应用。图标由 `@MainActor SweepApplications.icon(for: SweepOwner) -> NSImage?` 提供；nil 时 UI 使用通用符号。
- 新 scan 会取消并替换旧 scan；scan 替换 scan 不返回 `.busy`。扫描期间若与清理或撤销冲突，scan 的 `AsyncThrowingStream` 抛出 `.busy`；清理/撤销请求若与扫描或另一项清理/撤销冲突，则在创建批次前同步抛出 `.busy`。
- 清理默认使用 `.trash`；所在卷没有废纸篓时抛出 `.trashUnavailable`，绝不自动降级为直接删除。直接删除必须先调用 `prepareDirectDeletion` 获取服务持有的一次性确认令牌；令牌有效期 60 秒、仅最新令牌有效，调用准备方法本身绝不删除。`clean` 收到失效令牌时在创建批次前抛出 `.invalidConfirmation`。界面每次都要明确写出「直接删除（不可撤销）」、项目数量和分配大小；没有「不再询问」。用户取消不得调用 `clean`。
- `FileManager.trashItem(at:resultingItemURL:)` 是按路径操作。执行前要紧邻复核路径、身份、保护条件并刷新运行应用状态，但复核与系统搬移不是原子操作，仍存在无法完全消除的竞争；不得宣称无竞争，也不得绕开此 API。
- 大目录的安全复核和删除都可以取消。直接删除授权绑定所选扫描根身份；其当前子树须通过保护条件预查，随后相对目录描述符删除，不跟随软链或跨卷。支持 `RENAME_EXCL` 时，根项先单次同卷移动到原目录旁的 `拂尘未完成的删除-<UUID>` 并保留原名；否则原地删除，不用覆盖式改名。目录名复核与 `unlinkat` 不是原子操作。任务同步等待实际删除，崩溃残留可被下次扫描看到，但绝不自动续删；重新清理仍需重新选择及逐次确认。
- 适合拆分的隔离目录和 exFAT 原地树最多并行四个顶层子树。批次仍按用户所选项串行；部分失败或取消后等待各子树停止，再返回真实结果。
- `clean` 与 `undo` 的请求级错误在创建批次前同步抛出；只有成功返回 `SweepBatch` 后才有进度或按项结果。`SweepBatch.progress` 的 `completed/total` 表示已有终态的项目数/总数；批次按路径稳定排序并串行执行。开始后取消也必须 `await result()`，不能把进度流取消当作丢弃结果。`result() async throws` 返回最终结果或实际错误。
- 最终结果的每项使用 `url/outcome`，可能为 `.trashed`、`.deleted`、`.restored`、`.failed(SweepFailure)` 或 `.notStarted`。部分清理须作为 `.failed(.partialRemoval(recoveryLocation:))` 或 `.failed(.recoveryRequired(location:))` 等真实结果呈现恢复位置/不可恢复说明，不得伪装成未执行或整体成功。
- `SweepBatchResult.undoReceipt` 仅在当前进程有效，最多保留最近 8 个批次；超出额度、进程退出或回执失效/已使用时，`undo` 在创建批次前抛出 `.undoUnavailable`。撤销验证废纸篓项目身份、原位置仍为空且父路径安全，不覆盖后来出现的文件；位置冲突作为 `.failed(.destinationOccupied)` 呈现。失败项保留供重试，成功项不重复执行。
- 成功移入系统废纸篓但所在卷不支持安全无覆盖改名时，`SweepBatchItemResult.outcome` 仍为 `.trashed`，同时 `canRestoreInFinderOnly == true`，界面提示「可在访达废纸篓中恢复」。此项不进入应用内撤销回执；混合批次只为可在应用内恢复的项目提供回执，全部只能在访达恢复时回执为 `nil`。

## 日常工具

```swift
package protocol DailyToolsService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    var states: AsyncStream<[DailyTool: DailyToolState]> { get }
    func activate(_ tool: DailyTool, until: Date?) async throws
    func deactivate(_ tool: DailyTool) async throws
}
```

`availability` 与拂尘一致，用于准确区分平台不支持/后端未接入、权限不足、已就绪；这也是设置胶囊不从任意错误字符串猜测权限的依据。

- 工具为 `.keepAwake` / `.hideDesktopIcons` / `.showHiddenFiles`。
- 状态为 `.unavailable(reason:)` / `.inactive` / `.active(until: Date?)` / `.failed(String)`，文本由后端本地化。
- `states` 每次读取必须建立独立订阅（设置页与工具页可能分别订阅），立即发送**包含全部工具的完整回读快照**，然后持续推送实际状态；不是增量字典。缺失条目显示「正在读取状态」且禁用，不能补作关闭。
- 订阅是纯读，不得修改系统设置。订阅取消用 `onTermination` 释放观察资源，但不应撤销已经启用的工具。
- available 状态流意外结束会显示连接中断并禁用操作；只包含全部 unavailable 工具的终态快照允许正常结束。这使默认无后端实现无常驻任务。
- 开关绑定只读取 `states`；请求期间禁用该工具，绝不乐观翻转。成功返回不被当成状态变化；后端应在命令完成并实际回读后、返回前发布新快照。
- 命令错误与后端 `.failed` 均真实显示；不会吞错或假报成功。离开页面取消在途命令，迟到错误不会回写离开后的 UI。后端必须保证取消不会遗留未追踪的副作用。
- 保持唤醒提供 15 分钟、30 分钟、1 小时、直到退出。有限时长仅按用户操作时的当前时刻计算 deadline；UI 显示后端回读的真实到期日期/时间，不自行倒数或到期改成关闭。已启用时先关闭再改时长，避免悄悄续期。
- 其余两工具传 `until: nil`。nil 表示服务持有临时更改直到关闭/本应用退出，不代表永久更改。
- 服务所有者负责进程退出恢复与生命周期注册：**只撤销本应用确实做过、且未被其他应用/用户随后覆盖的更改**。不要在页面消失/取消订阅时恢复，不要添加全局重置或把其他进程的设置覆盖回初始快照。默认不可用实现没有更改可恢复。

## 产品和权限底线

- 完全磁盘访问只扩展允许读取的范围，不是扫描全盘的自动授权；用户主动发起扫描。
- 系统保护目录始终只读。普通删除移入废纸篓；拂尘的直接删除是不可撤销的独立操作，只能由用户逐次明确确认，且不得对保护路径、正在使用的应用包或未扫描路径开放。没有废纸篓时不得自动改为直接删除。
- 两模块均以普通权限运行，不使用风扇助手；不得连接 `com.serein.fanfold.helper`，不得写 SMC、改变风扇状态、调用 sudo 或触发助手安装/卸载。
- unavailable、权限不足、取消、部分不可读和失败必须保留不同语义；不得返回虚构的空结果或成功状态。

## App/UI 与截图接线

- 页面路由为 `SidebarPage.sweep` → `SweepView`，快捷键仍为 ⌘6。ViewModel 消费 `.progress(SweepScanProgress)`、`.finished(SweepScanResult)` 与真实错误；结果中的 `id/root/coverage` 是 UI 状态来源。
- 页面应区分未扫描、扫描中、扫描完成、覆盖不完整、权限受限、无可展示项、忙碌与失败等状态。不要自动扫描；取消扫描后不能保留可清理结果。选择状态、按钮可用性和直接删除确认均由服务契约约束，不能用 UI 推断的状态绕过 `canClean` 或确认令牌。
- 聚合节点没有 URL，不显示可打开/可清理操作；按节点 `kind` 显示本地化的「其余项目」或「其他小文件」。未知大小与不完整数据须明确保留未知/下界语义。保护节点可展示但只读。
- `SweepApplications.resolve` 提供应用名称，图标 API 在 Platform；解析不到名称或图标时使用通用回退，不阻塞扫描树。
- UI 保持现有设计系统，不新增视觉语言。截图 fixture 放测试支持代码，使用固定合成树覆盖未知大小、聚合、保护节点、覆盖受限与失败状态；不得把 fixture 注入生产默认服务或声称是真实扫描结果。
- 快照 renderer 位于 `Tests/HalcyonAppTests/Support/UISnapshotRenderer.swift`。若渲染拂尘完成态，应通过测试服务完整消费扫描事件后再渲染；默认场景仍展示后端不可用时的真实禁用原因。

## 本地化与验收建议

英文表已有用户可见模块名键改为 `"拂尘" = "Sweep"`。新增拂尘文案只在 Core/App 实际键确定后追加到 `Resources/App/Localization/en.lproj/Localizable.strings` 末尾 `/* 拂尘 */` 段；不要猜测键名或插值参数，也不要建立未接入运行时资源的 pending 文件。插值沿用 `%lld` / `%@` 约定。

建议集成后运行：

```sh
swift build
swift test --filter '[Ss]weep|scanner|walkerHonorsInjected|noUnlinkFlags|ModuleServicesTests|AppModelTests|AppModulesTests'
HALCYON_UI_SNAPSHOT_PAGES=sweep,dailyTools,settings \
  sh Scripts/dev/render-ui-snapshots.sh
sh Scripts/check/check-localization.sh
```

测试覆盖模块分组/映射/旧偏好键兼容、默认不可用、树排序与未知大小、覆盖状态、取消与迟到事件隔离、选择边界、令牌过期/重放/篡改、扫描代次、清理及撤销结果。真实文件动作仅使用工作树 `.build` 下的临时 fixture，禁止操作真实用户文件或系统废纸篓。

日常工具测试覆盖模块分组/映射/可见性/关闭回退、默认不可用及命令拒绝、每订阅完整状态、ready 事件消费、取消后迟到结果防护、非乐观工具状态、真实到期/失败快照、连接中断、取消命令后错误隔离及确定性时长。
