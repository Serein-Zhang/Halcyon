# 听岚 · Mistwhisper

工程标识为 SereinFan，产品名为「听岚 · Mistwhisper」。此仓库独立于 REA_FULL_ACCESS。

## 产品目标与当前能力

目标是可日常使用的独立原生 macOS 风扇监控与控制应用，不依赖第三方闭源应用或 helper。菜单栏展示真实温度与风扇 RPM，按实际机型区分支持情况、读数不可用、无风扇和实际零转速；不猜测未知机型的读数。控制支持系统自动、手动和自定义预设，并在结束控制或发生异常时安全交回系统自动控制。默认不写入硬件，实际控制前必须获得明确授权。

当前应用提供原生菜单栏实时监测；`swift run SereinFan --diagnostics` 是非 GUI 的只读诊断。手动和自定义预设的固定转速会话须由用户确认并取得管理员授权；仅对通过预检的 `Mac17,9` 开放，真实写入与恢复支持以该机型的实机验证为准。

- `Package.swift` 声明平台和 targets；在 Xcode 中直接打开此文件。
- `Sources/SereinFan/Mistwhisper.swift` 区分菜单栏应用、诊断与受授权的短生命周期控制进程。`sh Scripts/build-app.sh` 生成 `.build/Mistwhisper.app`，`swift test` 不写硬件。
- 项目硬性边界见同目录 `RULES.md`。不需要下载额外工具或申请签名身份即可本地开发当前版本。

## 工作方法

主会话先自行制定中文计划，依照仓库现状和可核实的证据拆分里程碑，逐项明确依赖、验收条件与授权门槛。根据实际依赖与新证据调整推进顺序，不硬编码节点顺序，不把只读遥测当作最终交付，也不在起步时一次下发全部工作。

分批并行推进互相独立、可各自验收的工作；共享文件与状态由单一写者处理，主会话负责集成和整体验收。任何阶段都不得越过 `RULES.md` 的授权门槛；到了菜单栏界面、交互设计与视觉验收等合适阶段，再使用适用的 UI skill。

### 本项目的成本与并行调度

- 本节仅适用于 SereinFan，不修改其他工程或 OMP 全局设置。主会话承担计划、关键裁决与集成；可独立交付的实现、调查和整理优先委派，避免昂贵主会话反复读取与复述源码。
- 用户偏好：6.1 Terra 使用 Max effort，6Luna 使用 xhigh effort（均按客户端分类）。遵守宿主实际可用的模型、effort、项目覆盖与计费边界；不把其他档位标成 Max/xhigh，不为满足名称擅改全局配置。
- 同一串行阶段内，依赖已满足、文件所有权不重叠的任务尽量在同一批并行。并发按真实独立工作量决定，不设置人为的小上限，也不因项目允许高并发而凑代理数；共享文件和桌面保持单一写者。
- 只向子进程传递目标、范围、契约、来源与验收条件；返回简短结果、证据及未知项，长内容放 artifact。主会话不逐个轮询、不重复审查已可程序核实的结果。
- 以最少工作完成可用行为；不对每个子任务追加 review、全面测试或重复验证。子进程实现期间不跑构建、测试或格式化；整合后由一个验收者运行一次覆盖改动的最窄检查，修复失败后仅重验受影响路径。界面和硬件能力仍须各自真实证据，不能用单元测试冒充实机成功。

### macOS 桌面操控

所有 macOS 桌面任务先读取并遵循全局 managed skill `macos-shared-desktop-coordination`；最高可用权限、跨进程唯一写者、前台交接、ref/session、headed/坐标降级、disposition/retry、batch 和清理规则均由该全局技能统一管理。本仓库只补充下面的听岚菜单栏入口与硬件安全边界。

### 菜单栏应用自动化

- 听岚的资源仍声明 `LSUIElement=true`，但 GUI 启动时切换为普通应用模式，显示主窗口和 Dock 图标；`computer.apps.open(...)` 应能返回主窗口，`window: null` 本身只说明未观察到窗口，不证明启动失败。关闭主窗口后菜单栏监测继续。启动前记录 `list-apps --app com.serein.mistwhisper` 的进程基线；已运行则复用，不发送 reopen 当探测。为验证本轮 GUI 更新而必须重启时，先确认无控制会话及未决确认，正常退出再启动，不强杀；最终清理仍只退出本轮启动且同一 process instance、无人接管、无控制会话或确认流程的进程。
- 用 `/opt/homebrew/bin/agent-desktop snapshot --app com.serein.mistwhisper --surface menu-bar-extras -i --compact` 查找状态项；按实际快照中 accessibility name 或 description 以「听岚 · Mistwhisper」开头的字段限定 ref，不用会随采样变化的 title 或 tooltip 识别。状态项暂未出现时先确认进程仍在；仅在焦点未被接管时执行一次 `open-system-surface --surface menu-bar-extras` 后重取。全屏或自动隐藏状态下仍不可读就记录为 AX 不可观测并停止，不退全屏、不切 Space、不移鼠标、不猜坐标，也不判为启动失败。
- 听岚状态项是双向 toggle。打开前必须明确 popover 未显示，关闭前必须紧邻动作重新确认它仍显示且仍归本轮；已达目标不点击，状态未知不点击。打开使用最新状态项 ref 执行 `agent-desktop click <ref> --wait-for 'button:退出听岚' --wait-timeout <bounded-ms>`，在同一动作中捕获 transient popover。共享前台下默认不再用 toggle 主动清理：用户切走会自动关闭；只有共同写锁和明确前台交接仍有效、fresh popover 观察刚确认打开时，才立即用 fresh menuitem ref 执行 `click <new-ref> --wait-for-gone 'button:退出听岚'`。不要仅凭开启动作返回的长期状态项 ref 决定反向点击，也不要用跨步骤 batch 模拟原子性；agent-desktop 1.3.1 曾对 batch 中的菜单栏 ref 返回 AXRole `-25201`。
- 动作内快照须确认“听岚”标题、温度、系统热压力、风扇实际转速和“退出听岚”；“固定转速与预设”只在当前数据使其存在时检查，不为凑齐验收项展开或修改。`gone: true` 和 `target_absent: true` 只证明等待 selector 消失，不证明整个 surface 已关闭；关闭验收还须在同一 process instance 下取得完整的 popover 根不存在或 `list-surfaces` 明确无该表面的证据。`WINDOW_NOT_FOUND`、权限错误、超时或读取失败只表示未知。动作送达与业务后置条件分别记录；未知送达遵循全局 `macos-shared-desktop-coordination` 的单次安全重试规则，不重放双向切换。
- 只读验证不得点击“应用固定转速…”、“使用系统自动转速”或旧版的“恢复系统自动控制”，不得触发预设写入、管理员授权、`--fan-worker`、sudo 或 SMC 写入。若出现警告、授权或确认表面，立即停止；仅可取消能明确归属本轮的提示，不用全局 Escape 或换通道绕过宿主、TCC 或项目授权门槛。
