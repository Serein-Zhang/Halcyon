# 修复听岚菜单栏自动化入口

## Context

另一个 OMP 进程把 `computer.apps.open(...)` 返回“没有窗口”当成无法继续，并要求用户手动点听岚菜单栏图标。听岚在 `Resources/Info.plist` 中声明 `LSUIElement=true`，初次启动本来就没有普通窗口；面板是 `AppDelegate` 中由状态栏按钮打开的 `NSPopover`。本次只修复 OMP 的操控路径并留下项目级说明：不改风扇控制逻辑，不点击“应用固定转速…”，不触发管理员授权，不写 SMC。

## Approach

1. 在 `.omp/AGENTS.md` 的“工作方法”中加入“菜单栏应用自动化”段落，固定以下项目约定，避免后续进程再次把无普通窗口误判成失败：
   - 启动 `.app` 后 `computer.apps.open` 的 `window: null` 对听岚是预期结果，不是启动失败；先用 `agent-desktop list-apps --app com.serein.mistwhisper` 确认进程。
   - 通过 `/opt/homebrew/bin/agent-desktop snapshot --app com.serein.mistwhisper --surface menu-bar-extras -i --compact` 读取听岚自己的状态栏项目；从最新快照中选择 accessibility name 以 `听岚 · Mistwhisper` 开头的限定 ref，再用 `agent-desktop click <qualified-ref>` 做无指针的 AXPress。
   - 点击后用 `agent-desktop snapshot --app com.serein.mistwhisper --surface popover -i --compact` 验证面板；只有面板已出现后才用窗口/Popover AX 控件。不得先用普通 `computer.window(...)` 判断菜单栏应用是否可操作，不得为露出自动隐藏菜单栏而移动鼠标或猜坐标。
   - 所有动作都读取 `disposition.delivery` 和 `disposition.retry`；送达不明时先重新观察 popover，只有 `retry: safe` 才以新 ref 重试。
2. 做一次只读实机路径验证，证明上述约定实际可用：
   - 先记录 `agent-desktop list-apps --app com.serein.mistwhisper` 的初始结果。若未运行，用 `computer.apps.open` 精确打开仓库内已存在且更新的 `.build/mistwhisper-ready.sC89VemL/Mistwhisper.app`；返回无窗口时继续按菜单栏应用处理。若该隔离产物已不存在，则运行 `sh Scripts/build-app.sh release` 生成 `.build/Mistwhisper.app` 后打开它；构建和启动均不得进入 `--fan-worker` 或任何控制路径。
   - 获取 app-scoped `menu-bar-extras` 快照，点击听岚状态项的限定 ref；若快照暂时未包含状态项，先确认进程仍在，再用 `agent-desktop open-system-surface --surface menu-bar-extras` 打开可无头读取的系统表面，随后重新获取 app-scoped 快照，不使用全局坐标。
   - 获取 `popover` 快照并确认存在标题“听岚”、温度/系统热压力/风扇实际转速区域，以及“应用固定转速…”和“退出听岚”控件；只观察，不展开或提交控制。
   - 用新的 `menu-bar-extras` 快照和新 ref 再次点击状态项关闭 popover，确认 `popover` 表面已消失。仅当本步骤启动前应用未运行时，最后用 `agent-desktop close-app com.serein.mistwhisper` 恢复初始进程状态；如果执行时已由用户运行，则保持其运行。
3. 不修改 `Sources/SereinFan/*`：现有 `AppDelegate.togglePanel()`、`showPanel()` 和状态栏 accessibility label 已提供所需语义入口，问题是 OMP 选择了普通窗口 API 而没有使用 `menu-bar-extras` 表面。完成后保留 `.omp/AGENTS.md` 的项目级操作约定，作为后续 OMP 进程的默认路由。

## Critical files & anchors

- `.omp/AGENTS.md` — “工作方法”；加入本项目专用的菜单栏自动化约定，确保后续 OMP 会话自动加载。
- `Resources/Info.plist` — `LSUIElement=true`；解释启动后没有普通窗口是设计行为。
- `Sources/SereinFan/AppDelegate.swift` — `applicationDidFinishLaunching(_:)`、`togglePanel()`、`showPanel()`；状态项和 popover 的现有语义入口，不做代码修改。

## Verification

- 工作目录：仓库根目录；前置条件是 `/opt/homebrew/bin/agent-desktop status` 中 Accessibility 为 `granted`。Screen Recording 只用于截图，本路径的 AX 快照和点击不依赖管理员授权。
- 新行为检查：启动听岚但不手动点击菜单栏；app-scoped `menu-bar-extras` 快照必须返回 accessibility name 以“听岚 · Mistwhisper”开头的状态项。对其限定 ref 执行无头 `click` 后，app-scoped `popover` 快照必须显示“听岚”标题和只读硬件区域；这证明 OMP 不再要求用户手动打开面板。
- 安全检查：整个验证中不得出现 SecurityAgent 管理员授权窗口，不得点击“应用固定转速…”，不得调用 `--fan-worker`、`sudo` 或任何 SMC 写入入口。若出现意外授权窗口，立即用面板内“取消”或 Escape 关闭并停止，不输入凭据。
- 清理检查：关闭 popover 后，`agent-desktop snapshot --app com.serein.mistwhisper --surface popover -i --compact` 应报告表面不存在；若本次启动了应用，`close-app` 后 `list-apps --app com.serein.mistwhisper` 应为空。

## Assumptions & contingencies

- 当前已确认 `agent-desktop` 1.3.1 支持 app-scoped `menu-bar-extras` 和 `popover` 表面，Accessibility 与 Screen Recording 均已授权；Automation 为 `unknown` 不影响 AX 状态项操作。
- 若点击返回 `delivered_unverified` 或 `retry: unsafe`，先读取 `popover`；已出现即视为成功，未出现则不重复点击，并报告送达未知。若返回 `retry: safe`，重新获取状态项快照和 ref 后只重试一次。
- 若 Accessibility 在执行时变为 denied，停止验证并报告权限阻塞；不修改 macOS 安全设置，也不通过其他工具绕过。
