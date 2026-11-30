# 空间透镜与日常工具：后端接入契约

## 当前交付与边界

两模块已恢复侧栏「工具」分组、设置开关与页面路由。视图菜单固定为空间透镜 ⌘6、日常工具 ⌘7、帮助 ⌘8；关闭当前模块仍回到概览，旧 `halcyon.module.<rawValue>` 偏好直接复用。概览不添加无数据卡片。

生产默认是 `UnavailableSpaceLensService`、`UnavailableDailyToolsService`：明确报告未接入；扫描及工具启用/关闭均抛出 `ModuleServiceError.unavailable`。没有磁盘遍历、系统设置修改、本地假开关、假进度或演示数据。真实后端尚未实现，默认页面不可操作是准确的能力状态。

本交付没有构建、运行测试、操作桌面或启动/退出 App。视觉、快捷键实机与最终构建验收由集成主会话执行。

## 代码与注入点

- `Sources/HalcyonCore/App/ModuleServices.swift`：UI 无关的协议、状态、树节点与错误。
- `Sources/HalcyonApp/App/ModuleServiceEnvironment.swift`：默认不可用实现、环境键与设置状态胶囊。
- `Sources/HalcyonApp/Features/SpaceLens/SpaceLensView.swift`、`Sources/HalcyonApp/Features/DailyTools/DailyToolsView.swift`：页面与可测试的 `@MainActor` 状态消费模型。
- `AppDelegate.init(activateOnLaunch:spaceLensService:dailyToolsService:)` 接受服务；`hosted(...)` 为窗口与面板注入同一实例。核心分支接入只需在组合根换对象，不改页面。
- SwiftUI 环境键：`\.spaceLensService`、`\.dailyToolsService`。未显式注入时仍是不可用服务。

## 空间透镜

```swift
package protocol SpaceLensService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    func scan(_ scope: SpaceLensScope) -> AsyncThrowingStream<SpaceLensEvent, Error>
}
```

- `ModuleBackendAvailability` 为 `.unavailable(reason:)` / `.needsPermission(detail:)` / `.ready`，原因必须已本地化，不能以零或空结果表示不可用。
- `SpaceLensScope` 为 `.startupVolume` / `.folder(URL)`；页面提供系统文件夹选择器，不在进入页面时自动扫描。
- 状态卡允许「刷新状态」重读 capability。权限变更后由用户刷新或重新进入页面；契约没有隐式权限提示或后台轮询。
- `.progress(scannedBytes:items:)` 只提交真实累计计数，没有预计百分比。未收到计数时页面只显示不定进度。
- 成功必须发出一次 `.finished(root:unreadable:)` 并结束流。未返回结果便正常结束会呈现失败；抛出的真实错误会直接呈现。`finished` 是终态，后续事件不再消费。
- `SpaceLensNode` 用 URL 为稳定标识，`size: Int64?` 未知为 nil、真实零值为 0，`children` 为子树，`isProtected` 为后端的保护判断。页面在完成时一次性递归按大小降序排序，未知排最后，同大小按 URL 稳定排序。
- 大纲可展开，名称保留完整换行，显示大小、受保护/不可读标记；`unreadable` 列表包含未进入树的失败位置，并明确提示结果可能不完整。
- 取消、离开页面、关闭模块会取消消费任务。使用请求身份隔离，旧任务迟到的结果/错误不能覆盖新请求。
- **后端必须在 stream 的 `continuation.onTermination` 中终止底层遍历**；只停止推送而继续扫描不符合契约。正常完成也需释放遍历资源。不要持有形成循环引用的 continuation。
- 对 `.folder(URL)` 由实现处理安全作用域访问生命周期，并在成功/失败/取消时配对释放；不得通过全盘扫描来替代用户选择。

## 日常工具

```swift
package protocol DailyToolsService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    var states: AsyncStream<[DailyTool: DailyToolState]> { get }
    func activate(_ tool: DailyTool, until: Date?) async throws
    func deactivate(_ tool: DailyTool) async throws
}
```

`availability` 同空间透镜，用于准确区分平台不支持/后端未接入、权限不足、已就绪；这也是设置胶囊不从任意错误字符串猜测权限的依据。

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
- 系统保护目录始终只读。本阶段没有删除接口、树图或删除按钮。以后任何产品删除只能使用 `FileManager.trashItem`，不能加绕过选项。
- 两模块均以普通权限运行，不使用风扇助手；不得连接 `com.serein.fanfold.helper`，不得写 SMC、改变风扇状态、调用 sudo 或触发助手安装/卸载。
- 后端不得在 unavailable/needsPermission 时返回成功或虚构空数据；权限拒绝、取消、部分不可读、失败必须有不同语义。

## 集成主会话：截图接线（不改 renderer 所有权）

`Tests/HalcyonAppTests/UISnapshotRenderer.swift` 当前第 63–76 行 `hosted` 增加两个环境键的默认不可用服务注入；第 82 行已有 `SidebarPage.allCases`，所以两页默认的浅/深/900 pt 截图会自动纳入，无需再添加 switch 分支。

`Tests/HalcyonAppTests/ModuleServicesTests.swift` 提供共享的测试限定 `ModuleSnapshotFixtures`（固定小树、保护节点、未知大小、不可读 URL；固定到期、关闭与无期限启用三种工具状态），不在产品源码携带演示数据。补 ready 结果截图建议：

1. 将 `renderPages()` 改为 `async throws`；在渲染前真正消费脚本化扫描：

   ```swift
   let lens = SpaceLensViewModel()
   await lens.start(.startupVolume, service: ModuleSnapshotFixtures.spaceLensService).value
   ```

2. 用 `hosted` 渲染以下内容（服务键放在传给 `hosted` 的内容内部，以免被 helper 的默认键覆盖），分别按浅/深与内容宽度 900/660 pt 输出：

   ```swift
   SpaceLensView(model: lens)
       .environment(\.spaceLensService, ModuleSnapshotFixtures.spaceLensService)
   DailyToolsView(model: DailyToolsViewModel(states: ModuleSnapshotFixtures.toolStates))
       .environment(\.dailyToolsService, ModuleSnapshotFixtures.dailyToolsService)
   ```

   日常工具脚本流持续打开，每个订阅立即发送同一固定回读，真实启用/到期状态不会被误标连接中断；初始模型取的也是同一回读快照。以上是**测试固定数据**，不可替换生产 unavailable 默认。

3. 建议文件名 `spaceLens-ready-{light,dark}[-narrow].png`、`dailyTools-active-{light,dark}[-narrow].png`。保持 ready 服务只作用于专门场景，默认场景必须继续证明后端未接入时的禁用原因。

本分支未修改 `UISnapshotRenderer.swift`，也未生成或复核截图。

## 本地化与验收建议

原目录不存在 `_pending` 先例；按任务指定新建 `Resources/App/Localization/_pending/ModulesRestore.strings`，提供新增键及英文，须由本地化所有者去重合并到正式英文表，pending 表本身不进入运行时资源。插值沿用 `%lld` / `%@` 约定。

建议集成后最窄检查：

```sh
swift test --filter AppModelTests
swift test --filter ModuleServicesTests
HALCYON_UI_SNAPSHOT_PAGES=spaceLens,dailyTools,settings \
  sh Scripts/dev/render-ui-snapshots.sh
sh Scripts/check/check-localization.sh
```

测试覆盖模块分组/映射/可见性/关闭回退、默认不可用及命令拒绝、每订阅完整状态、递归排序与未知大小、ready 事件消费、权限/错误/提前结束、取消后迟到结果防护、非乐观工具状态、真实到期/失败快照、连接中断、取消命令后错误隔离及确定性时长。没有真实硬件或系统设置调用；未执行上述命令。
