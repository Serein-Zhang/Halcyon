# 历史遗留清单

范围：应用、Widget、助手与应用测试；Core、Platform、UI、C 及其测试；脚本、CI、资源、文档和 `.omp` 三组交叉盘点。检索旧产品名 `SereinFan`、`Fanfold`、`fanfold`、「折扇」、`Mist`／`MistCore`、「听岚」、「空间透镜」及 `SpaceLens`／`spaceLens`（含 C 宏和大小写变体）。「折扇」作为当前风扇模块中文名不在清理范围。运行时入口、持久协议和归档证据不能用“没有静态调用方”判死。

## 本片区已处理

| 文件 | 行／定位 | 现状 | 处理 |
|---|---|---|---|
| `AGENTS.md` | 原项目概览、targets、快照路径 | 活跃指南称当前功能是旧产品功能集，使用过时模块状态及路径 | 用清晏现有能力、现行目录和产品说明替代；保留安全边界。 |
| `CONTRIBUTING.md` | 原 36，功能域表 | 使用「空间透镜」及 `Features/SpaceLens` | 更正为 `Features/Sweep` 和实际 Core、Platform 归属，日常工具单列。 |
| `docs/architecture/REPOSITORY.md` | 原 target 表、命名节 | 活跃 target 速查混入旧名和过期说明 | 活跃表使用现名；历史改名决策留在 ADR。 |
| `README.md`、`docs/product/PRODUCT.md`、`docs/architecture/ARCHITECTURE.md` | 功能、路线图与窗口行为 | 部分已接入的能力还写成待实现 | 按可见源码区分现有、限条件可用与待实现；补充标准窗口行为。 |
| `Scripts/check/sparkle-update-smoke.sh` | `SPARKLE_ROOT` | 用大写 `artifacts/Sparkle`，其余构建脚本及现有 SwiftPM 工件目录为小写 `artifacts/sparkle`；大小写敏感卷无法找到框架 | 对齐实际大小写；明确 `CDPATH` 和 EXIT trap 的静态检查，不更改发布源、私钥账户或测试流程。 |

## 需要其他片区协作

行号为盘点时的定位，集成后以所列符号或文案为准。这里只列后续建议，未在本轮改动这些文件或已有本地化条目。

| 文件 | 行／定位 | 现状 | 建议 |
|---|---|---|---|
| `.omp/AGENTS.md` | 8、12、18 | 把状态词、模块协议等已实现能力统称未实现；链接声称存在 M0–M3 构想，实际产品说明已改为现状／路线图；target 列表不完整 | 写明状态词、模块开关、拂尘扫描和清理可用；进程列表在本片区基线未发现采样或页面调用，日常工具集成前仍注入 `UnavailableDailyToolsService`，主会话以最终源码和测试确认两项状态。更新 target 列表和产品说明锚点，不动旧助手说明或账户。 |
| `Sources/LicenseTool/main.swift` | 95，`verify(publicKey:licencePath:)` | 非法许可证错误还写 `FANFOLD1`；实际由 `LicenseCodec.decode` 验证 `HALCYON1-` | 改成现行格式或通用的格式错误提示，不改许可证编码、验证或前缀。 |
| `Tests/HalcyonCoreTests/Formatting/FormattingTests.swift` | 86，`settingsKeysUseFanfoldDomain` | 名字提旧域，断言全部是现用 `halcyon.settings.*` | 改测试名为 `settingsKeysUseHalcyonDomain`，保留兼容断言。 |
| `Sources/CSMC/include/CSMC.h`、`Sources/CSMC/include/SMCTelemetry.h` | 各 1–2 | `MISTWHISPER_*` 是当前有效的头文件保护宏，不是死代码 | CSMC 维护者可统一保护宏为 `HALCYON_*`，核对无外部宏引用，并验证 C、C++ 与 Swift 导入；不碰数据结构和 ABI。 |
| `Sources/CSMC/include/PrivilegedLaunch.h` | 1–2 | `FANFOLD_PRIVILEGED_LAUNCH_H` 仅是有效头文件保护宏 | 同上；不改特权助手行为。 |
| `Resources/App/Localization/en.lproj/Localizable.strings` | 762、918、923、934 | 主模块 `折扇` 已译 `Fans`，三个旧英文引用仍用 `Fanfold`（例如 `Open Fanfold`） | 统一为当前 `Fans` 术语；保留中文键与位置。现有条目不归本片区。 |
| `Sources/HalcyonApp/App/MainWindowView.swift` | 262–279，`BrandPaperTile` | 注释称引导、帮助、设置共用；源码、测试及脚本中未见实例化 | 外壳维护者在集成后复核；若仍无调用，删类型与陈旧注释。 |
| `Sources/HalcyonApp/App/ThemeManager.swift` | 48–54，`setTheme` | 精确标识只见定义；外观模式入口使用 `setMode`，并未调用它 | 外壳维护者核对主题选择是否接入；若仍无调用，移除此 setter，不改读取链和主题持久键。 |
| `Sources/HalcyonApp/Features/Overview/HistoryCard.swift` | 7–90，`HistoryCard` | 只见视图定义，未见源码、测试或脚本调用 | 总览维护者复核集成后是否复用；若无引用，删孤立卡片和随之失去唯一引用的代码。 |
| `Sources/HalcyonCore/App/Settings.swift` | 23–25，`settingsDisclosureExpanded` | 只见旧折叠设置键生成器，未见调用，也未见该字符串族的其他 C/Swift 使用 | Core 维护者核对后可删空壳生成器；不清理或改名现有 UserDefaults 数据。 |
| `Sources/HalcyonUI/Foundation/DesignTokens.swift` | 94、131，`x4_5`、`primaryReadoutFont` | 在源码、测试和脚本中只见各自声明 | 设计系统维护者确认没有下一轮使用再移除；不影响使用中的 `primaryReadout` 尺寸令牌。 |
| `Sources/HalcyonUI/Components/ButtonStyles.swift` | 348，`hoverHighlight` | 只见修饰器入口定义 | 设计系统维护者在集成后核实是否仍无调用；如删除，核对其私有实现是否需要同步删除。 |
| `Sources/HalcyonApp/Features/` 的其余实时视图 | `MainWindowView` 注入 `surfaceIsActive`、`AppModel.record` 推送历史 | 已接入活动门控的图表和动画暂停；仍在观察共享模型且未门控的页面并不保证完全停止重算 | 各页维护者如测到隐藏或遮挡时仍重算昂贵读数，用既有 `surfaceIsActive` 冻结该页的显示快照；不要停止菜单栏、告警或硬件安全所需采样。 |

## 必须保留及证据边界

| 文件 | 行／定位 | 现状 | 建议 |
|---|---|---|---|
| `Sources/HalcyonCore/App/AppModules.swift`、`Settings.swift` | 8、28–29 | `.sweep` 的 rawValue 为 `spaceLens`，生成 `halcyon.settings.module.spaceLens.enabled`；`AppModulesTests.sweepModuleKeepsItsLegacySettingsKey` 断言兼容 | **保留**。仅清理显示名和源码路径。若未来确有理由改存储名，先实现一次性迁移并优先保留已有新值；需另行授权。 |
| `Resources/*/Info.plist`／entitlements、助手定义、`LicenseAccess.swift`、`LicenseCodec.swift` | 各当前标识声明 | 应用和 Widget bundle ID、助手标识、许可证钥匙串服务、app group、`HALCYON1-`、已有偏好键均是用户持久状态或跨进程协定 | **保留**，不改名、不迁移。 |
| `.omp/AGENTS.md`、`.omp/RULES.md`、`README.md` | 旧助手与迁移说明 | `com.serein.fanfold.helper` 是单独保留的旧助手，现应用不使用 | **保留**说明。不安装、不卸载、不连接、不修改。 |
| `Scripts/release/make-release.sh`、`docs/release/RELEASING.md` | 默认 `ACCOUNT`、Sparkle 节 | `fanfold` 是原 Sparkle 私钥的钥匙串 account；已发布索引 URL 和旧版迁移步骤仍有用户依赖 | **保留**，不改账户、签名密钥或更新源。 |
| `Tests/LicenseCoreTests/LicenseCodecTests.swift` | 69，`FANFOLD2-` 测试输入 | 旧/无效前缀的拒绝测试，不是当前编码或已失效夹具 | **保留**负例。 |
| `CHANGELOG.md`、`docs/architecture/decisions/0004-identity-rename.md`、`docs/development/SAMPLING-PERFORMANCE.md`、`.omp/plans/archive/` | 迁移与采样基线 | 旧名称、路径及未完成状态记录的是当时的事实 | **保留**历史记录；不写回为现在的路径或能力。 |
| `Scripts/check/fixtures/`、`Scripts/release/dmg-fixture.sh`、`Resources/` | 更新烟测、DMG 夹具、应用和 Widget 构建 | 三个烟测夹具均由烟测脚本调用；DMG 夹具是手动入口；图标与本地化资源由脚本复制和系统读取 | 不按缺少 Swift 引用判死。未发现可确认已经失效的夹具或资源。 |
| `Sources/HalcyonApp/Integrations/{Intents,Widget}`、`Sources/HalcyonWidget/`、`Sources/HalcyonHelper/` | 启动注册、扩展入口、LaunchDaemon | AppIntents、WidgetKit、launchd、AppKit 委托方法由系统调用，涉及跨进程协议 | 不把系统回调、默认环境和公开测试入口列作死代码。 |

候选以源码、测试、脚本和运行时入口旁证为主；未对历史提交、外部下游或动态加载作全符号证明。源码外无法证实的调用不等于零调用；范围外候选由文件所有者在集成后复核。
