# 清晏 · Halcyon

工程标识为 Halcyon（仓库与 Swift package），产品名为「清晏 · Halcyon」，风扇模块沿用「折扇」之名。本仓库由 SereinFan（「折扇 · Fanfold」）迁移而来并保留其全部 git 历史；SereinFan 已归档（本机 `~/Developer/SereinFan_archive`，GitHub `Serein-Zhang/SereinFan` 只读）。此仓库独立于 REA_FULL_ACCESS。
仓库目录布局、target 职责、命名与分支约定以 [docs/architecture/REPOSITORY.md](docs/architecture/REPOSITORY.md) 为准。

## 产品目标

常驻菜单栏的原生 macOS 工具箱，把 macOS 原生缺少或做得不好用的几件事补齐，并做得准确、直观、可撤销：总览与状态词（清晏／微澜／风起）、性能（整机 0–100% CPU 与进程列表）、散热与风扇（「折扇」模块）、拂尘（磁盘占用可视化与清理）、日常工具、电池、网络诊断。完整构想、模块分期（M0–M3）、状态词规则、自身资源预算与待决问题见 `docs/product/PRODUCT.md`（转写自用户的《清晏》产品构想 PDF）；与 PDF 不同之处以该文件开头的「本仓库的当前决定」为准。

## 当前能力

已实现菜单栏与主窗口监测：概览状态词与模块开关、CPU/内存性能、散热与传感器历史/提醒、风扇 RPM、系统热压力、功耗和电池。主温度来源可选，长期汇总历史可选择在本机保存；性能页尚无进程列表，尚未接入网络诊断。折扇支持系统自动、档位、预设、曲线、自动规则，异常时尝试交回系统；没有风扇的 Mac 也可使用按固定芯片温度触发的高温降载或内置屏调暗。拂尘支持磁盘占用浏览与清理；日常工具含保持唤醒、临时隐藏桌面图标、可调时长的键盘清洁、显示器睡眠、锁屏、屏保、取色、剪贴板转纯文本、图片识字、清空和撤销剪贴板改动、请求应用正常退出及推出外置磁盘。首次引导和设置可查看可选权限；⌘Q 收起到菜单栏，侧栏可拖宽并记忆。另有小组件、快捷指令、全局快捷键、Pro 离线许可证与 14 天试用、Sparkle 更新及中英双语。风扇控制仅适用于原生运行清晏且有 1–4 台风扇的 Apple 芯片 Mac；`Mac17,9` 经实机验证，其余符合条件机型为测试版，实际写入与恢复以实机验证为准。`swift run Halcyon --diagnostics` 是非 GUI 的只读诊断。

## 标识与后台助手

- 应用 `com.serein.halcyon`，小组件 `com.serein.halcyon.widget`，后台助手 `com.serein.halcyon.helper`（`/Library/PrivilegedHelperTools/`、`/Library/LaunchDaemons/`），钥匙串服务 `com.serein.halcyon.license`，app group `<TEAMID>.com.serein.halcyon`，设置键前缀 `halcyon.`，许可证前缀 `HALCYON1-`。厂牌名尚未确定，前缀暂用 `com.serein`；以后换厂牌名需再做一次标识迁移并重装助手。
- 助手首次安装需要一次管理员授权，之后切换风扇模式不再要求密码；它只接受由 Team 5NVURXBRZM 签名、标识为 `com.serein.halcyon` 的客户端。本机另有折扇时期安装的旧助手 `com.serein.fanfold.helper`：它只接受旧 bundle ID，清晏连不上也不使用它，只会在自身启动时发现风扇处于手动模式、或收到终止信号时把风扇交回系统自动。按用户要求保留，不卸载、不替换；需要移除时由用户在终端运行 `sudo launchctl bootout system/com.serein.fanfold.helper`，再删除 `/Library/LaunchDaemons/com.serein.fanfold.helper.plist` 与 `/Library/PrivilegedHelperTools/com.serein.fanfold.helper`。
- SwiftPM targets 为 `HalcyonApp`、`HalcyonPlatform`、`HalcyonHelper`；小组件可执行文件为 `HalcyonWidget`，应用可执行文件为 `Halcyon`。
- 应用可执行文件从 `SereinFan` 改名为 `Halcyon` 后，已装助手会在设置中显示「需要更新」；更新需由用户在现场通过设置授权一次，Agent 不得触发。ad-hoc 构建或签名身份改变也可能要求更新助手。

## 分发

不上架 Mac App Store，只通过官网与 GitHub（`Serein-Zhang/Halcyon`）直接分发（Developer ID 签名、公证、Sparkle 更新），仓库只保留单一版本；新功能不必兼顾 App Store 沙盒，也不要重新引入版本分支。Sparkle 私钥沿用登录钥匙串 account `fanfold` 的那把，维护者签名材料在 `~/Library/Application Support/Halcyon/`。

## 分支与提交

- `main` 是唯一主干，始终保持可构建且自动化测试通过。
- `ui/library` 是设计系统的长期分支，定期与 `main` 双向同步。
- 其他工作使用短期 `<类型>/<模块>-<主题>` 分支，类型为 `feat`、`fix`、`refactor`、`docs`、`chore`、`test` 或 `perf`；PR 合入 `main` 后删除。不再使用 `module/*` 长期分支。
- 提交信息采用 Conventional Commits 前缀加中文摘要，例如 `refactor: 按功能域整理 HalcyonApp 目录`。

- `Package.swift` 声明平台和 targets；在 Xcode 中直接打开此文件。
- `Sources/HalcyonApp/App/HalcyonEntry.swift` 区分菜单栏应用、诊断与受授权的一次性安装进程。`sh Scripts/build/build-app.sh` 生成 `.build/Halcyon.app`，`swift test` 不写硬件。
- 项目硬性边界见同目录 `RULES.md`。

## 工作方法

主会话先自行制定中文计划，依照仓库现状和可核实的证据拆分里程碑，逐项明确依赖、验收条件与授权门槛。根据实际依赖与新证据调整推进顺序，不硬编码节点顺序，不把只读遥测当作最终交付，也不在起步时一次下发全部工作。

分批并行推进互相独立、可各自验收的工作；共享文件与状态由单一写者处理，主会话负责集成和整体验收。任何阶段都不得越过 `RULES.md` 的授权门槛；到了菜单栏界面、交互设计与视觉验收等合适阶段，再使用适用的 UI skill。

改动界面（`Sources/HalcyonUI`、`Sources/HalcyonApp` 的视图）前先读 `docs/product/DESIGN.md` 与 `.omp/plans/archive/UI_HANDOFF.md`：后者保留当前 UI 交付的验收证据与未测边界。

### 本项目的成本与并行调度

- 本节仅适用于 Halcyon，不修改其他工程或 OMP 全局设置。主会话承担计划、关键裁决与集成；可独立交付的实现、调查和整理优先委派，避免昂贵主会话反复读取与复述源码。
- 使用「主会话 → 隔离主进程 → 子进程」三层调度。代理、模型、档位、Fast 和额度备用链由 PAREON 路由表统一管理（写在 omp 全局配置里），派发时按活的种类选 `pareon-*` 代理，不指定模型或档位。
- 并发上限与 `.omp/config.yml` 一致，为 96。用户嫌并发保守：能拆就拆细，互不依赖的子任务一次派齐，每个主进程同时跑 15–25 个子进程是常态；不要一波一波串行派，也不要为了等编译让子进程空等。
- 只向子进程传递目标、范围、契约、来源与验收条件；返回简短结果、证据及未知项，长内容放 artifact。主会话不逐个轮询、不重复审查已可程序核实的结果。
- 以最少工作完成可用行为；不对每个子任务追加 review、全面测试或重复验证。子进程实现期间不跑构建、测试或格式化；整合后由一个验收者运行一次覆盖改动的最窄检查，修复失败后仅重验受影响路径。界面和硬件能力仍须各自真实证据，不能用单元测试冒充实机成功。
- 构建和测试主要放到 Mac mini 上跑：`sh Scripts/dev/remote.sh swift build`、`sh Scripts/dev/remote.sh swift test --filter …`。脚本先把仓库同步到 mini 的镜像目录（默认 `~/Builds/Halcyon`，用 `HALCYON_REMOTE_DIR` 换目录），同一目录排队，不同目录最多 3 个同时跑（`HALCYON_REMOTE_SLOTS`）。并行的任务各用自己的目录。本机 MacBook 也可以编译测试，但同一时刻只跑一个：`flock /tmp/halcyon-local-build.lock swift test …`。快照目录写成本机绝对路径即可，脚本会换成 mini 上挂载的本机目录，输出直接写回本机。mini 上没有签名证书，要签名的打包、公证和发布仍在本机做；需要在 mini 上实机运行时用 `HALCYON_SIGN_IDENTITY=- sh Scripts/build/build-app.sh` 打 ad-hoc 包。
- Mac mini（`ssh mini`）整台专门给 Agent 用，可完全操控：直接在 mini 的真实桌面上操作和实机运行清晏，不需要虚拟机、虚拟屏或沙盒；可以用前台（真实点击、键盘、切换前台应用），也可以 sudo、安装或更新后台助手、切换风扇模式、应用曲线、运行校准。范围和收尾要求见 `RULES.md` 的 Mac mini 一条。本机 MacBook 上仍只用虚拟屏幕 AI_Screen 或后台操作，不装助手、不写 SMC。

### macOS 桌面操控

所有 macOS 桌面任务先读取并遵循全局 managed skill `macos-shared-desktop-coordination`；最高可用权限、跨进程唯一写者、前台交接、ref/session、headed/坐标降级、disposition/retry、batch 和清理规则均由该全局技能统一管理。本仓库只补充下面的清晏菜单栏入口与硬件安全边界。

### 菜单栏应用自动化

- 清晏的资源仍声明 `LSUIElement=true`，但 GUI 启动时切换为普通应用模式，显示主窗口和 Dock 图标；`computer.apps.open(...)` 应能返回主窗口，`window: null` 本身只说明未观察到窗口，不证明启动失败。关闭主窗口后菜单栏监测继续。启动前记录 `list-apps --app com.serein.halcyon` 的进程基线；已运行则复用，不发送 reopen 当探测。为验证本轮 GUI 更新而必须重启时，先确认无控制会话及未决确认，正常退出再启动，不强杀；最终清理仍只退出本轮启动且同一 process instance、无人接管、无控制会话或确认流程的进程。
- 用 `/opt/homebrew/bin/agent-desktop snapshot --app com.serein.halcyon --surface menu-bar-extras -i --compact` 查找状态项；按实际快照中 accessibility name 或 description 以「清晏 · Halcyon」开头的字段限定 ref，不用会随采样变化的 title 或 tooltip 识别。状态项暂未出现时先确认进程仍在；仅在焦点未被接管时执行一次 `open-system-surface --surface menu-bar-extras` 后重取。全屏或自动隐藏状态下仍不可读就记录为 AX 不可观测并停止，不退全屏、不切 Space、不移鼠标、不猜坐标，也不判为启动失败。
- 清晏状态项是双向 toggle。打开前必须明确 popover 未显示，关闭前必须紧邻动作重新确认它仍显示且仍归本轮；已达目标不点击，状态未知不点击。打开使用最新状态项 ref 执行 `agent-desktop click <ref> --wait-for 'radiogroup:风扇模式' --wait-timeout <bounded-ms>`，在同一动作中捕获 transient popover；不要用 `button:退出清晏` 作等待选择器，主窗口侧栏也有同名按钮，会误匹配主窗口。共享前台下默认不再用 toggle 主动清理：用户切走会自动关闭；只有共同写锁和明确前台交接仍有效、fresh popover 观察刚确认打开时，才立即用 fresh menuitem ref 执行 `click <new-ref> --wait-for-gone 'radiogroup:风扇模式'`。不要仅凭开启动作返回的长期状态项 ref 决定反向点击，也不要用跨步骤 batch 模拟原子性；agent-desktop 1.3.1 曾对 batch 中的菜单栏 ref 返回 AXRole `-25201`。
- 动作内快照须确认“清晏”标题、温度、系统热压力、风扇实际转速、分段控件“风扇模式”和“退出清晏”。`gone: true` 和 `target_absent: true` 只证明等待 selector 消失，不证明整个 surface 已关闭；关闭验收还须在同一 process instance 下取得完整的 popover 根不存在或 `list-surfaces` 明确无该表面的证据。`WINDOW_NOT_FOUND`、权限错误、超时或读取失败只表示未知。动作送达与业务后置条件分别记录；未知送达遵循全局 `macos-shared-desktop-coordination` 的单次安全重试规则，不重放双向切换。
- 只读验证不得点击风扇模式控件（自动／均衡／强劲／全速／预设／自定义）、「应用」或「安装…」「更新…」「重新安装…」「卸载…」，也不得触发预设写入、管理员授权、`--install-helper`、`--uninstall-helper`、sudo 或 SMC 写入。若出现警告、授权或确认表面，立即停止；仅可取消能明确归属本轮的提示，不用全局 Escape 或换通道绕过宿主、TCC 或项目授权门槛。本条只约束只读验证；在 Mac mini 上做风扇或助手验收时按 `RULES.md` 的 Mac mini 一条，不受本条限制。
