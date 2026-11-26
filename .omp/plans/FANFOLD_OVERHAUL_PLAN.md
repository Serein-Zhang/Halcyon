# 折扇 · Fanfold：常驻后台助手、改名换标、去模板化界面

## Context

用户提了四件事：
1. 把「听岚 · Mistwhisper」改名。
2. 换掉 Logo，不要 AI 味。
3. 去掉每次切换都要输管理员密码、点「允许接管」的流程，以及 5 分钟上限，改成像 Macs Fan Control 那样长期接管：装一次后台助手，之后开机、在自动／全速／自定义之间切换都不再验证。
4. 界面「AI 味太重」，要去模板化。

做完的状态：
- 应用叫「折扇 · Fanfold」，有扁平的半开折扇标志和 App 图标。
- 风扇控制由一个常驻 root 后台助手执行（LaunchDaemon + XPC）。首次切到非自动模式时装一次，之后切换即时生效。
- 退出 App、睡眠、过热时交回系统自动；下次启动恢复上次的模式。
- 界面换成单一琥珀强调色、等宽读数、刻度尺和细线分区的「仪器感」风格。

已核实的环境事实：
- 本机 Mac17,9（M5 Pro）、macOS 27.3。
- `security find-identity -v -p codesigning` 返回 0 个签名身份，所以 SMAppService.daemon 不可用：Apple DTS 说明 ad-hoc 签名的助手会失败。改用与 Macs Fan Control 相同的布局：本机 `/Library/LaunchDaemons/com.crystalidea.macsfancontrol.smcwrite.plist` 指向 `/Library/PrivilegedHelperTools/…`，带 MachServices。
- Xcode 和 `iconutil` 可用。

## 已定决策（用户在表单中选定）

- 名字：中文「折扇」，英文「Fanfold」，显示名「折扇 · Fanfold」。
- 标识：
  - bundle id `com.serein.fanfold`
  - 应用包 `.build/Fanfold.app`
  - 可执行文件名仍为 `SereinFan`（工程名不变）
- 标志：纸色底上的墨色半开折扇（几何见步骤 2）。
- 界面方向「仪器感」：
  - 全局只用一种强调色：琥珀，只给「热」和「折扇正在控制」。
  - 数据用等宽数字；温度用刻度尺代替彩色圆环；卡片换成细线分区。
  - 去掉彩色图标方块、渐变、发光胶囊、不可点卡片的悬浮抬起、到处的迷你曲线，以及数值下方的数据源小字。
- 退出 App：交回系统自动。下次启动（含开机自启）自动恢复上次选择的模式，不要密码。
- 转速范围：每台风扇最低到最高之间任意值，包括低于系统当前转速。安全靠后台助手的热保护，不靠「只能升速」。
- 取消每次切换前的确认对话框和 5 分钟上限。

## Approach

按下面顺序执行，每步结束时 `swift build` 与 `swift test` 都应通过。步骤 2、3 与步骤 4 互不依赖，可以并行，但需遵守下面两条：
- 文件所有权：
  - 步骤 2 只动 `Sources/Brand/`、`Sources/IconRenderer/`、`Resources/AppIcon.icns`。
  - 步骤 3 只动 `Sources/MistCore/`、`Sources/CSMC/`、`Sources/SereinFanHelper/`、`Tests/MistCoreTests/`。
  - 步骤 4 只动 `Sources/SereinFan/` 中的视觉文件。
- `Package.swift`、`Scripts/build-app.sh`、`.github/workflows/ci.yml`、`Resources/Info.plist` 由同一个写者按步骤顺序修改。

步骤 5 依赖步骤 3 与 4。

### 步骤 1：改名与身份迁移

**1. 替换旧名字和标识。** 把所有「听岚 · Mistwhisper」「听岚」「Mistwhisper」「mistwhisper」替换为「折扇 · Fanfold」「折扇」「Fanfold」「fanfold」，范围包括源码、测试、`Resources/Info.plist`、`Scripts/build-app.sh`、`.github/workflows/ci.yml`、`README.md`、`AGENTS.md`、`CONTRIBUTING.md`、`docs/*.md`、`.omp/AGENTS.md`。不改的：
- `CHANGELOG.md` 历史条目
- `.omp/plans/**`
- 下面第 5 条的迁移表

完成判据（只允许迁移文件命中）：

```
rg -n "听岚|Mistwhisper|mistwhisper" --glob '!CHANGELOG.md' --glob '!.omp/plans/**' --glob '!artifacts/**' --glob '!Sources/SereinFan/LegacyMigration.swift' --glob '!Tests/SereinFanTests/LegacyMigrationTests.swift'
```

**2. 具体字面量。**
- **`Resources/Info.plist`**：
  - `CFBundleDisplayName` = `折扇 · Fanfold`
  - `CFBundleIdentifier` = `com.serein.fanfold`
  - `CFBundleName` = `Fanfold`
  - 新增 `CFBundleIconFile` = `AppIcon`（图标文件在步骤 2 生成）
- **`AppDelegate.swift`**：
  - `windowFrameName` = `"FanfoldMainWindow"`
  - 窗口标题 `"折扇 · Fanfold"`
  - 菜单项 `"退出折扇"`
- **状态栏项无障碍标签**：前缀改为 `"折扇 · Fanfold"`。
- **`Settings.swift` 中的 `SettingsKey` 前缀**：`mistwhisper.settings.` → `fanfold.settings.`，保留后缀不变，即：
  - `temperatureUnit`
  - `menuBarDisplay`
  - `samplingIntervalSeconds`
  - `historyMinutes`
  - `chartRangeMinutes`
  - `highTemperatureAlert.enabled`
  - `highTemperatureAlert.thresholdCelsius`
- **预设键**：`FixedRPMPreset.storageKey` = `"fanfold.fixedRPMPresets.v1"`。
- **高温通知**：标题 `"折扇：温度偏高"`，identifier `"fanfold.highTemperature"`。
- **Logger subsystem**：`"com.serein.fanfold"`。

**3. 入口文件改名。** `Sources/SereinFan/Mistwhisper.swift` 改名为 `Sources/SereinFan/Fanfold.swift`，`enum Mistwhisper` 改为 `enum Fanfold`。GUI 分支的 bundle id 判断改为 `"com.serein.fanfold"`。

**4. 构建脚本与 CI。**
- `Scripts/build-app.sh`：`APP="$ROOT/.build/Fanfold.app"`。
- `ci.yml` 的 Verify 步骤：所有 `.build/Mistwhisper.app` 改为 `.build/Fanfold.app`。

**5. 一次性设置迁移。** 新建 `Sources/SereinFan/LegacyMigration.swift`：

```swift
enum LegacyMigration {
    static let legacyDomain = "com.serein.mistwhisper"
    static let doneKey = "fanfold.legacyMigrationDone"
    static let keyMap: [(old: String, new: String)]
    static func migrateIfNeeded(into defaults: UserDefaults, from legacy: UserDefaults?)
}
```

- `keyMap` 包含：
  - 6 个 settings 键（**不迁移** `highTemperatureAlert.enabled`，因为新 bundle id 没有通知权限，需要用户重新开启）
  - 预设键 `mistwhisper.fixedRPMPresets.v1` → `fanfold.fixedRPMPresets.v1`
- 规则：
  - `doneKey` 为 true 时直接返回。
  - 逐对复制：只在新键 `object(forKey:)` 为 nil 且旧键有值时复制。
  - 最后写 `doneKey = true`。`legacy` 为 nil 时也写。
- 调用位置：`Fanfold.main()` 的 GUI 分支，在创建 `AppDelegate` 之前执行：

  ```swift
  LegacyMigration.migrateIfNeeded(into: .standard, from: UserDefaults(suiteName: LegacyMigration.legacyDomain))
  ```

**6. `.omp/AGENTS.md` 菜单栏自动化段落。**
- bundle id 改为 `com.serein.fanfold`。
- 状态项名称前缀改为「折扇 · Fanfold」。
- 等待选择器改为 `button:退出折扇`。
- 动作内需确认的元素改为「折扇」标题、温度、系统热压力、风扇实际转速、「退出折扇」。
- 只读验证禁点清单改为：
  - 风扇模式控件（自动／均衡／强劲／全速／预设／自定义）
  - 「应用」
  - 「安装…」「更新…」「重新安装…」「卸载…」
- 同时禁止触发管理员授权、`--install-helper`、`--uninstall-helper`、sudo 或 SMC 写入。
- 产品描述里「每次固定转速会话需确认并授权」改为「首次安装后台助手需要管理员授权；之后切换模式不再授权」。
- 删除「固定转速与预设只在当前数据使其存在时检查」这一句（新界面没有该分区）。

### 步骤 2：品牌标志与 App 图标

**1. 新 library target `Brand`。** 文件为 `Sources/Brand/BrandMark.swift`，`package enum BrandMark`，只依赖 CoreGraphics。几何用 tile 单位：0…1，y 向下；半径为 ρ、角度为 θ（自 +x 轴逆时针，按 y 向上计）的点坐标是 `(C.x + ρ·cosθ, C.y − ρ·sinθ)`。

- **扇面**：圆心 `C = (0.5, 0.7321)`，外半径 `0.4464`，内半径 `0.125`。范围从 25° 到 155°，分为 6 片扇面；每片宽 19.1667°，片间缝隙 3°。第 k 片（k = 0…5）从 `25 + k·22.1667` 度到 `25 + k·22.1667 + 19.1667` 度，形状是填充的环形扇区。
- **扇轴**：圆点，圆心 `P = (0.5, 0.75)`，半径 `0.0402`，填充。
- **两根边骨**：从 P 分别连到 `(0.6133, 0.6793)` 和 `(0.3867, 0.6793)`，线宽 `0.0268`，圆头。用 `copy(strokingWithWidth:lineCap:lineJoin:miterLimit:)` 转成填充路径，并入同一路径。
- **API**：
  - `package static let glyphBoundsInTile = CGRect(x: 0.0954, y: 0.2857, width: 0.8092, height: 0.5045)`
  - `package static func glyphPath(inTile tile: CGRect) -> CGPath`
  - `package static func glyphPath(fitting rect: CGRect) -> CGPath`：把 `glyphBoundsInTile` 等比缩放进 rect 并居中。
  - 颜色常量（sRGB）：`paper = #F2EEE6`，`ink = #23272C`，`edge = #D9D3C7`。

**2. 开发工具 `IconRenderer`。** 新 executable target，文件 `Sources/IconRenderer/main.swift`，依赖 Brand、SwiftUI、ImageIO、UniformTypeIdentifiers。

- **用法**：`swift run IconRenderer <output.icns>`。
- **设计画布**：1024×1024 透明底，y 轴向下：用 CGContext 先平移再 `scaleBy(1, -1)`。
- **磁贴**：Apple 网格的连续圆角方形，`RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath`，填 paper。
- **描边**：先裁剪到磁贴路径，再以线宽 8 用 edge 色描磁贴路径，这样只剩内侧 4 单位，不画出磁贴外。
- **字形**：`glyphPath(inTile:)` 的 tile 取上面的 824 方框，填 ink。
- **输出**：在临时目录 `AppIcon.iconset` 中渲染 10 个 PNG：`icon_16x16.png`(16)、`icon_16x16@2x.png`(32)、`icon_32x32.png`(32)、`icon_32x32@2x.png`(64)、`icon_128x128.png`(128)、`icon_128x128@2x.png`(256)、`icon_256x256.png`(256)、`icon_256x256@2x.png`(512)、`icon_512x512.png`(512)、`icon_512x512@2x.png`(1024)，括号内为像素边长；再执行 `/usr/bin/iconutil -c icns <iconset> -o <output>`。非零退出码时打印错误并以 1 退出。
- 运行一次，提交生成的 `Resources/AppIcon.icns`。

**3. `Package.swift`。**
- 新增：
  - `.target(name: "Brand")`
  - `.executableTarget(name: "IconRenderer", dependencies: ["Brand"])`
  - product `.executable(name: "IconRenderer", targets: ["IconRenderer"])`
- `SereinFan` 依赖加 `"Brand"`。

**4. `Scripts/build-app.sh`。**
- 在签名之前 `cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"`。
- `ci.yml` 的 Verify 步骤增加 `test -f .build/Fanfold.app/Contents/Resources/AppIcon.icns`。

**5. 应用内标志。**
- 新增 `Sources/SereinFan/BrandGlyph.swift`：`struct BrandGlyph: Shape`，`path(in:)` 返回 `Path(BrandMark.glyphPath(fitting: rect))`。
- 删除 `Components.swift` 中的 `AppGlyph`，三处调用全部换成 BrandGlyph（尺寸见步骤 4），字形填 `.primary`，不加磁贴：
  - `MainWindowView` SidebarBrand
  - `MenuBarPanel` header
  - `SettingsView` AboutView
- 状态栏图标：`AppDelegate.updateStatusItem()` 不再用 `fanblades`／`fanblades.fill`，改为一张 22×14 pt 的模板图：
  - 用 `NSImage(size:flipped: true)` 的 drawing handler 生成，在 `NSGraphicsContext.current?.cgContext` 上 addPath，路径为 `BrandMark.glyphPath(fitting: rect.insetBy(dx: 0, dy: 0.5))`，然后 fillPath。
  - 设置 `isTemplate = true`，只生成一次并缓存。
  - 不要用 `NSBezierPath(cgPath:)`：部署目标是 macOS 13，而它需要 macOS 14。

### 步骤 3：MistCore 常驻控制（协议、控制器、安装器、后台助手）

**1. 共享协议。** 新建 `Sources/MistCore/FanHelperProtocol.swift`：

```swift
package enum FanHelper {
    package static let label = "com.serein.fanfold.helper"
    package static let protocolVersion = 1
    package static let installedHelperPath = "/Library/PrivilegedHelperTools/com.serein.fanfold.helper"
    package static let launchDaemonPlistPath = "/Library/LaunchDaemons/com.serein.fanfold.helper.plist"
    package static let bundledHelperRelativePath = "Contents/Library/LaunchServices/com.serein.fanfold.helper"
    package static let clientRequirementArgument = "--client-requirement"
    package static let appBundleIdentifier = "com.serein.fanfold"
}
@objc package protocol FanHelperXPC {
    func perform(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void)
}
package enum HelperRequest: Codable, Sendable, Equatable { case status, automatic, fixed([Int: Int]) }
package enum HelperControlState: Codable, Sendable, Equatable {
    case automatic
    case applying([Int: Int])
    case holding([Int: Int])
    case fallback(String)     // 安全保护已交回系统；保持自动，直到下一次 fixed
    case failed(String)       // 未能确认交回系统；拒绝新的 fixed，需重启 Mac
    case unsupported(String)  // 机型或架构不支持；从不写 SMC
}
package struct HelperReply: Codable, Sendable, Equatable {
    package let protocolVersion: Int
    package let state: HelperControlState
    package let error: String?
}
```

请求与回复都用 JSONEncoder／JSONDecoder 编码。

**2. 控制器。** 新建 `Sources/MistCore/FanController.swift`，取代 `FanOverride`，声明为 `package final class FanController`。

复用 `FanOverride.swift` 中这些部分（复制过来改写；原文件在步骤 5 删除，本步保留以免 App 层断编译）：
- `IO`、`Conditions`（`temperature` 改为始终读取，不再以 nominal 为前提）、`Fan` 键名结构
- `readLimits`、`readSpeeds`、`requireInventory`、`requireMode`、`mode`、`readRPM`、`requireFormat`、`read`、`write`
- `liveIO()`
- `supportedModel = "Mac17,9"`，改为 `package static`，App 也用它判断是否支持

删除以下内容，且**不再出现**：
- `requireHeadroom`
- 温度 30 °C 下限和 75 °C 上限
- `Progress`
- 一次性 `engage`／`check` 结构

策略常量（软件策略，不是 Apple 阈值）：

| 名称 | 值 |
|---|---|
| tick | 1 s |
| convergenceWindow | 20 s |
| echoGrace | 3 s |
| rpm 容差 | `max(0.10 × target, 150)` |
| guardTemperature | 95.0 °C，连续 5 个 tick |
| unreadableTemperature | 不触发交回 |
| reclaimWindow | 60 s |
| stall | 实测 < 0.5 × 最低转速，连续 5 个 tick |
| nearMax | 目标 ≥ 0.95 × 最高转速 |
| release | 最多 3 次，间隔 300 ms |

API：

```swift
package struct FanControlError: LocalizedError { package let message: String; package var errorDescription: String? { message } }
package private(set) var state: HelperControlState = .automatic
package var temperatureReadable: Bool                 // io.conditions().temperature != nil
package init(io: IO)                                   // IO、Conditions 也声明为 package
package static func live() throws -> FanController   // 非 arm64 抛错
package func recoverAtLaunch()
package func apply(_ targets: [Int: Int]) throws
package func tick()
package func releaseAll(reason: String?)
package func markFallback(_ reason: String)          // 仅在 state == .automatic 时设为 .fallback
```

**`recoverAtLaunch()`**
- 机型不是 `supportedModel` 时：state 设为 `.unsupported("此机型（…）不支持风扇控制")`，不写任何键。
- 否则读 F0md／F1md，任何一个为 1 就调用 `releaseAll(reason: nil)`。

**`apply(targets)` 的校验。** 任一项失败都抛 `FanControlError(message)`，且不写任何键：
- state 不是 `.failed` 或 `.unsupported`
- 机型受支持
- FNum == 2
- 目标非空，且键只能是 {0, 1}
- 热压力不是 serious、critical 或 unknown；所有目标都 nearMax 时（例如用户在过热时选「全速」）跳过这一项
- 每台目标风扇的 limits 可读，且目标整数落在 `[ceil(min), floor(max)]`

**`apply(targets)` 的写入。** 校验通过后：
- 先对**不在** targets 中、但 mode == 1 的风扇写 mode 0。
- 再按 id 升序处理每台目标风扇：
  - mode 为 0 时写 1，并回读确认为 1；回读不是 1 就 `releaseAll("风扇 N 未能进入手动模式")` 后抛错。
  - 写 target（float 小端）。
- 最后 state 设为 `.applying(targets)`，记录 `appliedAt` 和 `echoDeadline = now + echoGrace`，清空各计数。

**`tick()`** 只在 `.applying`／`.holding` 时执行，按下面顺序检查：
1. **机型不符**：交回。
2. **热压力**：为 serious、critical 或 unknown，且并非所有目标都 nearMax 时，交回，原因为「系统热压力升高（…），已交回系统自动」。
3. **温度**：可读且 ≥ 95 时 hotCount += 1，否则清零。hotCount ≥ 5 且并非所有目标都 nearMax 时，交回，原因为「芯片温度持续达到 95 °C，已交回系统自动」。
4. **读风扇状态**：对每台受控风扇读 mode、target、actual。读取失败计数，连续 3 次失败就交回，原因为「无法读取风扇状态」。
5. **被收回**：mode == 0，或过了 echoDeadline 后 target ≠ 请求值，记为一次「被收回」。
   - 若 `lastReassertAt` 在 60 s 内：交回，原因为「风扇模式被系统或其他风扇软件改动，已交回系统自动」。
   - 否则重新写入 mode 1 和 target，然后设 `lastReassertAt = now`、`echoDeadline = now + 3s`。
6. **`.applying` 阶段**：所有受控风扇的 |actual − target| 都在容差内时，转为 `.holding(targets)`。`now − appliedAt > 20s` 仍未全部收敛时，交回，原因为「风扇 N 未能在 20 秒内达到 X RPM（实测 Y）」。
7. **`.holding` 阶段**：任一风扇 stall 计数 ≥ 5 时，交回，原因为「风扇 N 转速异常（实测 Y RPM）」。

上面的「交回」都指 `releaseAll(原因)`。

**`releaseAll(reason)`**
- state 为 `.unsupported` 时什么都不做（不读、不写）。
- 否则对所有 mode == 1 的已知风扇写 mode 0 并回读，最多 3 次，间隔用 `Thread.sleep` 300 ms；读取失败按「未确认」处理。
- 全部回读为 0：state 设为 `reason == nil ? .automatic : .fallback(reason)`。
- 否则：state 设为 `.failed("未能确认风扇已交回系统自动控制：…")`。

**3. App 侧 XPC 客户端。** 新建 `Sources/MistCore/FanHelperClient.swift`，`package actor FanHelperClient`：

```swift
package init()
package func send(_ request: HelperRequest) async throws -> HelperReply   // 3 s 超时
package func connectionGeneration() -> Int
package func drop()                                    // 主动 invalidate 并置空
```

- **连接**：在 `send` 中懒创建 `NSXPCConnection(machServiceName: FanHelper.label, options: .privileged)`。
  - `remoteObjectInterface = NSXPCInterface(with: FanHelperXPC.self)`
  - `interruptionHandler` 和 `invalidationHandler` 都捕获 `ObjectIdentifier(connection)`，执行 `Task { await self.forget(id) }`；私有 `forget(_:)` 只在当前保存的连接就是这个 id 时把它置空，不再调用 `invalidate()`
  - `resume()` 之后 `generation += 1`
  - App 运行期间保持同一连接。助手按连接判断归属，连接断开就交回。
- **单次请求**：用 checked continuation 加一个只允许 resume 一次的锁盒。
  - `remoteObjectProxyWithErrorHandler` 出错、3 s 超时（`DispatchQueue.global().asyncAfter`）：抛 `FanHelperError.unreachable(String)`。
  - 回复无法解码：抛 `FanHelperError.invalidReply`。

**4. 安装器。** 新建 C 文件 `Sources/CSMC/PrivilegedLaunch.c` 和 `include/PrivilegedLaunch.h`，并把 header 加进 `module.modulemap`。本步旧的 `FanSessionSupport.{c,h}` 保持不动（步骤 5 删除）。新函数从旧函数复制并改写：
- `OSStatus CSMCValidateExecutable(const char *path)`：来自 `CSMCFanValidateExecutable`，去掉 code identity 输出参数，其余检查不变。
- `OSStatus CSMCAuthorize(AuthorizationRef, const char *path, const char *prompt)`：来自 `CSMCFanAuthorize`。
- `OSStatus CSMCVerifyPrivilegedLaunch(void)`：来自 `CSMCFanVerifyWorker`。
- `OSStatus CSMCLaunchPrivileged(AuthorizationRef, const char *path, const char *argument, FILE **output)`：来自 `CSMCFanLaunchWorker`，参数数组改为 `{argument, NULL}`。

新文件**不**提供旧的 `CSMCFanPrepareChannel`、`CSMCFanInstallSignalHandlers`、`CSMCFanStopSignal`、`CSMC_FAN_CODE_IDENTITY_MAX_SIZE`。

新建 `Sources/MistCore/HelperInstallation.swift`：

```swift
package enum HelperInstallStatus: Equatable, Sendable { case notInstalled, outdated, installed }
package enum HelperInstallation {
    package static func status(appBundle: Bundle = .main) -> HelperInstallStatus
    package static func install() async throws
    package static func uninstall() async throws
    package static func runPrivileged(_ operation: PrivilegedOperation) -> Int32   // root 一次性进程
    package static func designatedRequirementOfSelf() throws -> String
}
package enum PrivilegedOperation { case install, uninstall }
```

**`status`**：只读，非特权。
- plist 或已安装助手不存在：`.notInstalled`。
- 已安装助手的字节与 bundle 内 `bundledHelperRelativePath` 的字节不同：`.outdated`。
- plist 的 `ProgramArguments` 不等于 `[installedHelperPath, "--client-requirement", designatedRequirementOfSelf()]`：`.outdated`。
- 否则：`.installed`。
- 只在启动、安装后、卸载后，以及 XPC 失败后调用，不要每次采样都调用。

**`designatedRequirementOfSelf`**：`SecCodeCopySelf` → `SecCodeCopyDesignatedRequirement` → `SecRequirementCopyString`。ad-hoc 签名时结果是 `cdhash H"…"`。

**`install`／`uninstall`**（非特权一侧），在后台线程执行：
1. 复用旧 `workerPath()` 的全部检查，并删掉旧函数：
   - bundle id 为 `com.serein.fanfold`
   - 扩展名为 `.app`
   - 可执行文件名为 `SereinFan`
   - 解析后的路径一致
   - `geteuid() != 0`
2. `CSMCValidateExecutable(path)`。
3. `AuthorizationCreate`。
4. `CSMCAuthorize(auth, path, prompt)`，prompt 为「折扇需要安装后台助手。之后切换风扇模式不再需要密码。」；卸载时为「折扇需要移除后台助手。」。
5. `CSMCLaunchPrivileged(auth, path, "--install-helper"／"--uninstall-helper", &output)`。
6. 用 `fread` 读到 EOF，然后 `fclose`，再 `AuthorizationFree(auth, [.destroyRights])`。
7. 判断结果：最后一个非空行等于 `OK` 即成功。以 `ERROR ` 开头时抛出其后的文字；其他情况抛「后台助手安装未完成」。

**`runPrivileged(.install)`**（root）。每个失败都打印 `ERROR <原因>` 并返回非零：
1. 要求 `geteuid() == 0` 且 `CSMCVerifyPrivilegedLaunch() == errAuthorizationSuccess`。
2. 自身路径：`proc_pidpath` → `realpath`，必须以 `/Contents/MacOS/SereinFan` 结尾；去掉这个后缀得到 bundle 根，必须以 `.app` 结尾。
3. `SecCodeCopySelf` + `SecCodeCheckValidity`，然后算出 DR 字符串。
4. 源助手为 `<bundle>/Contents/Library/LaunchServices/com.serein.fanfold.helper`，用 `SecStaticCodeCheckValidity(kSecCSStrictValidate)` 校验。
5. 执行 `/bin/launchctl bootout system/com.serein.fanfold.helper`，忽略失败。
6. `/Library/PrivilegedHelperTools` 不存在时创建，权限 0755、属主 root:wheel。
7. 写助手：`.new` 临时文件，`O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW`，权限 0755，`fchown(0,0)`，写入后 fsync，再 rename 覆盖 `installedHelperPath`。
8. 写 plist：用 `PropertyListSerialization` 生成 XML，同样经 `.new` 临时文件 rename 到 `launchDaemonPlistPath`，权限 0644、属主 root:wheel。键如下：
   - `Label`
   - `ProgramArguments` = `[installedHelperPath, "--client-requirement", DR]`
   - `MachServices` = `{label: true}`
   - `KeepAlive` = `{SuccessfulExit: false}`
   - `AssociatedBundleIdentifiers` = `[com.serein.fanfold]`
9. 执行 `/bin/launchctl bootstrap system <plist>`。退出码非零时以 `ERROR` 打印 stderr。
10. 打印 `OK`，`fflush(stdout)`，返回 0（`ERROR` 行同样在返回前 `fflush(stdout)`）。

**`runPrivileged(.uninstall)`**：同样先校验 root 和授权启动，然后 bootout，unlink plist 和助手（忽略 ENOENT），最后打印 `OK`。

**5. 后台助手。** 新 executable target `SereinFanHelper`，依赖 MistCore，在 `Package.swift` 加 product `.executable(name: "SereinFanHelper", targets: ["SereinFanHelper"])`。

**`Sources/SereinFanHelper/main.swift`**
- 参数必须恰好是 `[path, "--client-requirement", req]`，且 `geteuid() == 0`，否则 `exit(EX_USAGE)`。
- `SecRequirementCreateWithString` 失败时 `exit(EX_CONFIG)`。
- 创建 `HelperDaemon(clientRequirement:)`，调用 `start()`，再 `dispatchMain()`。

**`Sources/SereinFanHelper/HelperDaemon.swift`**：`final class HelperDaemon: NSObject, NSXPCListenerDelegate, @unchecked Sendable`。所有可变状态只在串行队列 `queue`（label `com.serein.fanfold.helper.control`）上访问。

`start()`：
- 创建 `FanController.live()`；抛错时 state 为 `.unsupported`。
- 调用 `recoverAtLaunch()`。
- `controller.temperatureReadable` 为 false 时，记一次日志 `temperature unavailable`。
- 信号：SIGTERM 和 SIGINT 先 `signal(…, SIG_IGN)`，再在 queue 上用 `DispatchSource.makeSignalSource` 处理，处理函数为 `releaseAll(nil)` 后 `exit(0)`。
- 电源通知：`IORegisterForSystemPower`，refcon 传 `Unmanaged.passUnretained(self).toOpaque()`；`IONotificationPortSetDispatchQueue(port, queue)`；回调里的 `messageArgument` 转为 `Int(bitPattern:)` 作为 `IOAllowPowerChange` 的 notificationID。消息常量取自 IOKit/IOMessage.h，写成 UInt32 字面量：

  | 消息 | 值 | 处理 |
  |---|---|---|
  | CanSystemSleep | `0xE0000270` | `IOAllowPowerChange` |
  | SystemWillSleep | `0xE0000280` | 若 state 为 `.applying(t)`／`.holding(t)` 且有 owner：`resumeTargets = t`，`releaseAll(nil)`，停 timer；然后 `IOAllowPowerChange` |
  | SystemHasPoweredOn | `0xE0000300` | 在 queue 上 `asyncAfter` 5 s：有 `resumeTargets` 且 owner 仍在时 `apply`，成功则启动 timer，抛错则 `markFallback("唤醒后未能恢复：…")`；最后清空 `resumeTargets` |

- XPC：`NSXPCListener(machServiceName: FanHelper.label)`，delegate 为 self，然后 `resume()`。

`listener(_:shouldAcceptNewConnection:)`：
- `connection.setCodeSigningRequirement(clientRequirement)`（macOS 13+ API）
- `exportedInterface = NSXPCInterface(with: FanHelperXPC.self)`
- `exportedObject = HelperSession(daemon: self, id: ObjectIdentifier(connection))`
- `invalidationHandler` 在 queue 上调用 `connectionEnded(id)`
- `resume()`，返回 true

`HelperSession.perform`：在 queue 上解码请求并调用 `handle(_:from:)`，再编码回复。`handle` 的行为：

| 请求 | 处理 |
|---|---|
| `.status` | 不做任何事 |
| `.automatic` | `releaseAll(nil)`，`owner = nil`，`resumeTargets = nil`，停 timer |
| `.fixed(t)` | `try apply(t)`；成功则 `owner = id`，启动 1 s timer（每次调用 `tick()`；状态离开 applying／holding 时停 timer，并把 `owner` 置空）；失败则把 error 放进回复 |

回复内容：`HelperReply(protocolVersion: 1, state: controller.state, error: …)`。

`connectionEnded(id)`：`id == owner` 时：`owner = nil`，`resumeTargets = nil`；若 state 为 applying／holding，则 `releaseAll(nil)` 并停 timer。

日志统一用 `Logger(subsystem: "com.serein.fanfold", category: "helper")`，记录 apply、release、fallback 和 failed。

**6. 入口与打包。**
- `Fanfold.swift` 的 switch 新增两个分支（`["--fan-worker"]` 留到步骤 5 删除）：
  - `["--install-helper"]` → `exit(HelperInstallation.runPrivileged(.install))`
  - `["--uninstall-helper"]` → `exit(HelperInstallation.runPrivileged(.uninstall))`
  - usage 文案不列这两个内部参数
- `Scripts/build-app.sh`，在 `swift build` 之后执行：
  - `mkdir -p "$APP/Contents/Library/LaunchServices"`
  - `cp "$BIN_DIR/SereinFanHelper" "$APP/Contents/Library/LaunchServices/com.serein.fanfold.helper"`
  - `/usr/bin/codesign --force --sign - --identifier com.serein.fanfold.helper <该文件>`，必须在应用整体签名**之前**
- `ci.yml` 的 Verify 步骤增加：`test -x .build/Fanfold.app/Contents/Library/LaunchServices/com.serein.fanfold.helper`

**7. 控制器测试。** 新建 `Tests/MistCoreTests/FanControllerTests.swift`：把旧 `FanOverrideTests.swift` 里的 `FanRig` 复制进来（IO 字段同名，类型改为 `FanController.IO`），用 `rig.time` 推进时间。旧测试文件在步骤 5 与旧实现一起删除。断言下列行为：
  1. `apply([0: 4100, 1: 4701])` 的写入序列严格为 F0md=[1]、F0Tg（4100 的字节）、F1md=[1]、F1Tg（4701 的字节），state 为 `.applying`。
  2. 目标 999 或 9000 时抛错，且 `rig.writes` 为空。
  3. 实测为 3800、目标为 2400 时允许写入（新规则）。
  4. 回显出现且实测进入容差后，tick 一次转为 `.holding`。
  5. 20 s 内未收敛时，写 F0md=[0]、F1md=[0]，state 为 `.fallback`，原因包含「20 秒」。
  6. 热压力为 serious 时立即交回；全部目标都 nearMax 时不交回。
  7. 温度 ≥ 95 °C 连续 5 个 tick 才交回，4 个 tick 时不交回。
  8. mode 被改为 0 时重写一次；60 s 内再次被改时交回，并给出对应原因。
  9. mode 0 写入始终失败时，state 为 `.failed`。
  10. `recoverAtLaunch` 释放残留的手动模式；机型为 Mac16,1 时 state 为 `.unsupported` 且没有写入。

### 步骤 4：视觉系统去模板化（仪器感）

**1. `Theme.swift` 重写。**
- 尺寸常量：
  - `pagePadding = 28`
  - `sectionSpacing = 28`
  - `rowSpacing = 12`
  - `controlRadius = 8`
- 颜色：
  - `heat`：亮色 sRGB(0.761, 0.384, 0.106)，即 #C2621B；暗色 sRGB(0.941, 0.627, 0.294)，即 #F0A04B
  - `alarm` = `Color(nsColor: .systemRed)`
  - `faint` = `Color(nsColor: .tertiaryLabelColor)`
  - `rule` = `Color(nsColor: .separatorColor)`
  - `track`：亮色黑 8%，暗色白 10%
- 删除：
  - `cardFill`、`cardStroke`、`insetFill`、`shadow`、`raisedShadow`、`raisedStroke`
  - `power`、`adapter`、`cpu`、`history`
  - `fanTints`、`fanTint`
  - `ControlMode.tint`：本步把它的调用处（DashboardView、FanControlView、MainWindowView、MenuBarPanel）改为 `controlMode.involvesFanfold ? Theme.heat : Color.secondary`（`involvesMistwhisper` 已在步骤 1 改名为 `involvesFanfold`；步骤 5 删除 `ControlMode` 时随之消失）
  - `TemperatureSensorGroup.tint` 和 `.symbol`
- `TemperatureScale`：
  - 保留 `warmFrom`／`hotFrom`／`criticalFrom`、`level`、`gaugeRange`、`gaugeFraction`（有测试）。
  - 删除 `stops`、`components`、`color`、`textColor`、`textNSColor`、`gaugeColorStops`。
  - 新增 `static func valueColor(_ celsius: Double?) -> Color`：nil → `.secondary`；< 80 → `.primary`；80..<95 → `heat`；≥ 95 → `alarm`。
- 主窗口与弹出面板的根视图加 `.tint(Theme.heat)`，让原生 Toggle、Picker、Slider、prominent 按钮都用琥珀色。

**2. 字体。** 删除 `ValueLayers.swift` 中的 `NSFont.roundedDigits`，新增 `NSFont.instrumentDigits(size:weight:)` = `.monospacedDigitSystemFont(ofSize:weight:)`。所有原调用处都改用它；SwiftUI 中 `design: .rounded` 的两处改为默认 design 加 `.monospacedDigit()`。字号：

| 位置 | 字号与字重 |
|---|---|
| 页面标题（PageHeader） | 22 semibold |
| 分区标题 | 13 semibold，`.secondary` |
| 概览主温度 | 44 light |
| 概览风扇 RPM | 30 light |
| 统计读数 | 22 regular |
| 弹出面板温度 | 30 light |
| 弹出面板 RPM | 15 regular |
| 传感器行数值 | 14 regular |

- 单位用同字体、`max(11, 0.45×)` 字号、`.secondary`。
- 原始键和元信息用 `.system(size: 11, design: .monospaced)`，颜色 `Theme.faint`。

**3. 组件增删（`Components.swift`／`Motion.swift`／`ValueLayers.swift`）。**

删除：
- 组件：`IconBadge`、`CardTitle`、`PressureChip`、`StatusDot`、`TemperatureRing`、`GaugeArc`／`GaugeArcView`
- 卡片：`CardModifier`、`CardChrome` 和 `.card(...)` 扩展
- `Sparkline` 的 `showsFill` 及其 LinearGradient 填充
- `GaugeBarView` 中的 `CAGradientLayer`，改为纯色 layer
- 入场级联：`Entrance`、`EntranceStage`、`.entrance()`、`.entranceStage()`、`EntranceRevealedKey`、`entranceRevealed`、`Motion.entrance`／`entranceStep`／`entranceSteps`／`entranceDelay`
- `Motion.reveal`
- `InteractionState.lift` 和 `TileButtonAppearance` 的 shadow

注意：`TileButtonStyle` 本身留到步骤 5 删除，那时它的使用者已经移除。

新增：
- **`SectionHeader(title:trailing:)`**：标题 13 semibold `.secondary`，trailing 为 `.caption` `.secondary`，与内容间距 8。
- **`PressureLabel(pressure:)`**：文字「系统热压力 正常」加一个 6 pt 圆点，不用胶囊。圆点颜色：nominal 为 `.secondary`，fair 为 heat，serious／critical 为 alarm，unknown／nil 为 faint。`.help` 和无障碍标签、值保持原文。
- **`Readout(label:value:unit:size:color:help:)`**：上方标签 `.caption` `.secondary`，下方为 instrumentDigits 的 RollingReadout。
- **`ScaleBar`**：替代 TemperatureRing 和 RPMBar 的渐变条，复用 GaugeBarView 的 CA 滑动机制。
  - 轨道高 4 pt、圆角 2，颜色 track。
  - 可选范围段：同高，颜色为 `.secondary` 的 0.35 不透明度。
  - 主标记：宽 2 × 高 12 pt 的竖线，颜色由参数给定。
  - 可选次标记：宽 1 × 高 8 pt，`.secondary`。
  - 可选控制目标标记：宽 2 × 高 8 pt，heat。
  - 刻度模式「温度」：20…110 °C 每 10° 一个 1×4 pt 的 faint 刻度，在 40／60／80／100 标数字（按当前单位换算）。
  - 刻度模式「两端」：在最低和最高处标数字。
- **分区**：上下内容之间放 `Divider()`，上下 padding 各为 `sectionSpacing / 2`。

本步删掉的组件在 `FanControlView.swift` 里也有使用（`CardTitle`、`IconBadge`、`.card(...)`、`design: .rounded`）。该文件在步骤 5 整体重写，本步只做保证编译的最小替换：`CardTitle` → `SectionHeader`，去掉 `.card(...)`，字体按上表替换，不调整其布局。

保留：
- `RollingReadout`、`ValueMotion`／`.motion`、`Motion.status` 颜色渐变
- PageHost 页面过渡（`Motion.page`／`pageTransition`）
- `QuietButtonStyle`、`SoftButtonStyle`、`RowButtonStyle`：悬停底色 `Color.primary.opacity(0.06)`，按下 0.10，圆角 8，不用强调色铺底
- `hoverHighlight`（传感器行）
- `FanGlyph`：改为 `fanblades` 轮廓、`.secondary`、18 pt、去掉背景圆；仍只在 surfaceIsActive 且未开启减弱动态效果时转动

**4. 历史图（`HistoryCharts.swift` 的 MetricChart）。**
- 删除 AreaMark 渐变，只保留 1.5 pt 的 LineMark。
- 序列颜色：温度用 heat；风扇 0 用 `.primary`；风扇 1 用 `.secondary`，虚线 [4, 3]；更多风扇用 faint；功耗用 `.secondary`。
- 网格线：faint，0.5 pt。坐标轴标签用元信息字体。

**5. 页面布局。** 以下各页都不保留卡片、彩色图标方块和数据源小字。小字改放 `.help`，例如「SMC PSTR：整机功耗」「SMC PDTR：外接电源输入」「全部核心，自上次采样」「风扇控制器当前追随的目标转速（F#Tg）」。

- **侧边栏（`MainWindowView`）**
  - SidebarBrand：24×15 的 BrandGlyph，右侧上「折扇」（`.headline`）下「Fanfold」（`.caption` `.secondary`）。
  - 列表行的 Label 图标用 `.symbolRenderingMode(.monochrome)`。
  - SidebarFooter：去掉 StatusDot。显示控制状态标题（折扇在控制时为 heat，否则 `.secondary`）、一行说明（`.caption`，最多 2 行）、Quiet 按钮「退出折扇」。
  - 页面切换过渡保留。

- **概览（`DashboardView`），从上到下：**
  1. PageHeader「概览」，副标题保留「型号 · 更新于 时间」，trailing 为 PressureLabel。
  2. 状态行（替代 ControlBanner）：只在控制状态不是「系统自动」时显示一行，内容为状态标题加说明。
  3. 主区：HStack，顶对齐，间距 40。
     - 左列（最小宽 260）：Readout「温度」44 light，颜色用 `valueColor`；说明「芯片 die 最高」；温度刻度的 ScaleBar，主标记为 heat，范围段为本次最低到最高；下方元信息「本次最低 X · 最高 Y」。
     - 右列：每台风扇一组，组间距 20。第一行为「风扇 N」（`.callout` `.secondary`）加 FanGlyph；第二行 RPM 30 light；然后是两端刻度的 ScaleBar，主标记 `.primary`，次标记为系统目标，折扇控制时另加 heat 的控制目标标记；最后一行元信息「目标 3,670 · 占最高 47%」。
  4. 分区线。
  5. 「历史」：SectionHeader，trailing 为 5／15／30 分钟的分段选择。下方依次是温度、风扇转速、功耗三张图，高度分别为 120／100／80。
  6. 分区线。
  7. 统计行：四个等分的 Readout——系统功耗（W）、适配器输入（W）、CPU 占用（%）、风扇模式（控制状态标题）。不加迷你曲线。

- **传感器（`SensorsView`）**
  - 自绘 SearchField 改为 `.searchable(text:placement: .toolbar, prompt: "搜索名称或原始键")`。
  - 每个已标注分组：SectionHeader（分组名；trailing 为「N 个 · 最高 X」）。
  - 行之间用 Divider，行内从左到右：
    - 名称（`.body`），下面原始来源（元信息字体）
    - Spacer
    - Sparkline 84×18（`.secondary`，无填充）
    - 最低／最高（元信息字体，宽 72，右对齐）
    - 数值（14 regular，`valueColor`，宽 72，右对齐）
  - 行悬停高亮保留。
  - 原始键分区：用 RowButtonStyle 的折叠头「SMC 原始传感器（未标注）· N 个」加旋转 chevron，展开后行样式同上。
  - 页脚说明文字保留。

- **设置（`SettingsView`）**
  - 保持原生 `Form(.grouped)`，PageHeader 改为 22 号字。
  - 关于区：40×25 的 BrandGlyph、「折扇 · Fanfold」、版本号。数据来源说明只放在这里。

- **弹出面板（`MenuBarPanel`，宽 360），从上到下：**
  1. 头部：20×12 的 BrandGlyph、「折扇」（`.headline`）和型号（`.caption`）；右侧 Quiet 按钮「打开主窗口」。
  2. 分区线。
  3. 温度：Readout「温度」30 light，说明「芯片 die 最高」，trailing 为 PressureLabel；下方不带刻度标签的温度 ScaleBar。去掉迷你曲线。
  4. 分区线。
  5. SectionHeader「风扇实际转速」；每台风扇一行：「风扇 N」、15 号 RPM、高 3 pt 的 ScaleBar。
  6. 分区线。
  7. 一行统计：「系统功耗 X W · CPU 占用 Y%」。
  8. 控制区：步骤 5 实现，本步保持原样。
  9. 页脚：Quiet 按钮「退出折扇」。

**6. 测试更新。**
- `MotionTests`：删除 lift 和 entrance 相关断言，保留 hover、press、reduce-motion 的断言。
- `FormattingTests`：
  - TemperatureScale 的 band 和 gaugeFraction 断言保留。
  - 新增 `valueColor` 分档断言：79.9、80、94.9、95、nil。
  - SettingsKey 默认值断言改用新键名。

### 步骤 5：App 控制模型与风扇控制界面

**0. 删除旧控制路径**（与本步其余改动同一次提交，否则无法编译）：
- 删除源文件：`Sources/MistCore/FanSession.swift`、`Sources/MistCore/FanOverride.swift`、`Sources/MistCore/FanAuthorizationSession.swift`、`Sources/CSMC/FanSessionSupport.c`、`Sources/CSMC/include/FanSessionSupport.h`；`module.modulemap` 去掉 `FanSessionSupport.h`。
- 删除测试：`Tests/MistCoreTests/FanOverrideTests.swift`、`Tests/MistCoreTests/FanAuthorizationSessionTests.swift`。
- `Fanfold.swift` 删除 `["--fan-worker"]` 分支；`AppDelegate.init` 删除 `executable:` 参数（只为旧 `FanControlClient` 服务），`Fanfold.main` 不再传入。
- 完成判据：`rg -n "FanControlClient|FanControlWorker|FanOverride|FanAuthorizationSession|CSMCFan|fan-worker" Sources Tests` 无输出。

**1. 模式。** 新建 `Sources/SereinFan/FanMode.swift`：

```swift
enum FanMode: Codable, Equatable, Sendable {
    case automatic
    case boost(BoostLevel)
    case preset(UUID)
    case custom([Int: Int])
    func title(presets: [FixedRPMPreset]) -> String
    func targets(for fans: [FanReading], presets: [FixedRPMPreset]) -> [Int: Int]?
}
```

- 标题：
  - `.automatic`：「系统自动」
  - `.boost`：均衡／强劲／全速
  - `.preset`：预设名；找不到时为「预设」
  - `.custom`：「自定义」
- `targets(for:presets:)` 在下列情况返回 nil：
  - `.automatic`
  - 风扇为空，或任一范围未知
  - 预设不存在，或与当前风扇不匹配（用 `FixedRPMPresetEditing.matchesFans`／`validTargets`）
  - 自定义目标不合法
- 持久化：键 `SettingsKey.lastMode = "fanfold.control.lastMode"`，值为 JSON Data。

**2. `BoostLevel.swift` 精简。**
- `enum BoostLevel: Int, CaseIterable, Codable, Sendable { case balanced = 50, strong = 75, full = 100 }`，保留 `fraction` 和 `title`。
- 新增 `func targets(for fans: [FanReading]) -> [Int: Int]?`：用 `FanTargetMath.target(fraction:in:)` 计算；任一范围未知时返回 nil。
- `FanTargetMath` 保留 `step`、`rounded`、`target(fraction:in:)`、`mapped`，删除 `verificationHeadroomRatio`、`spinningRatio`、`minimumVerifiableTarget`。
- 删除 `BoostBlocker`、`plan(for:)`、`BoostPlan`、`presetName`、`symbol`。

**3. `FanControlDraft` 预设 API 改为按 id 操作。**
- 删除：
  - `presetName`、`selectedPresetID`、`selectedPreset`
  - `selectPreset`、`clearManualDraft`、`hasManualInput`
  - `savePreset(fans:)`、`renameSelectedPreset`、`updateSelectedPreset`、`deleteSelectedPreset`
- 新增：
  - `loadDraft(from targets: [Int: Int])`
  - `savePreset(named: String, fans: [FanReading]) -> UUID?`
  - `renamePreset(id: UUID, to: String) -> Bool`
  - `updatePreset(id: UUID, fans: [FanReading]) -> Bool`
  - `deletePreset(id: UUID) -> Bool`
- 新方法内部仍用 `FixedRPMPresetEditing.adding`／`renaming`／`updating` 和原来的 `writePresets`。
- `validatedTargets(for:)` 去掉对已选预设的检查。

**4. `PanelState.swift` 重写。** 删除以下全部内容，以及 `ControlMode` 枚举：
- `PanelControlClient`、`extension FanControlClient`
- `Phase`
- `apply(_:preset:)`、`restore()`、`allowsApply`、`allowsRestore`
- `controlMessage`、`overrideDeadline`、`isSystemAutomatic`
- `startRestoration`

新内容：

```swift
protocol HelperControlling: Sendable {
    func send(_ request: HelperRequest) async throws -> HelperReply
    func connectionGeneration() async -> Int
}
protocol HelperInstalling: Sendable {
    func status() async -> HelperInstallStatus
    func install() async throws
    func uninstall() async throws
}
extension FanHelperClient: HelperControlling {}
struct LiveHelperInstaller: HelperInstalling   // 包装 HelperInstallation.status()/install()/uninstall()
enum HelperAvailability: Equatable { case checking, notInstalled, outdated, unreachable, ready, installing }
enum ControlStatus: Equatable {
    case automatic, applying(FanMode), controlling(FanMode, targets: [Int: Int]), fallback(String), failed(String), unavailable(String)
    func title(presets: [FixedRPMPreset]) -> String; func detail(presets: [FixedRPMPreset]) -> String; var isFanfoldControlling: Bool  // applying/controlling
}
struct InstallRequest: Identifiable, Equatable { let id = UUID(); let mode: FanMode }
@MainActor final class PanelState: ObservableObject {
    @Published var snapshot: HardwareSnapshot?
    @Published private(set) var mode: FanMode            // 持久化
    @Published private(set) var status: ControlStatus = .automatic
    @Published private(set) var helper: HelperAvailability = .checking
    @Published var installRequest: InstallRequest?
    @Published private(set) var message: String?
    @Published private(set) var isBusy = false           // select/confirmInstall/uninstallHelper 执行期间为 true
    init(client: any HelperControlling, installer: any HelperInstalling, defaults: UserDefaults = .standard)
    func checkHelper() async
    func select(_ mode: FanMode, presets: [FixedRPMPreset]) async
    func confirmInstall(presets: [FixedRPMPreset]) async
    func uninstallHelper() async
    func refresh(presets: [FixedRPMPreset]) async
    func resumeAtLaunch(presets: [FixedRPMPreset]) async
    func restoreForQuit() -> Task<String?, Never>?
    func keepOpenAfterFailedQuit()
    static func status(for reply: HelperReply, mode: FanMode) -> ControlStatus
}
```

`ControlStatus` 的显示文字（`targetsText` = 各风扇目标按 id 升序、千分位、用「 / 」连接，再加「 RPM」）：

| 状态 | title | detail |
|---|---|---|
| `.automatic` | 系统自动 | macOS 正在根据温度和负载调节风扇 |
| `.applying(m)` | m 的标题 | 正在切换… |
| `.controlling(m, t)` | m 的标题 | 折扇正在控制 · targetsText |
| `.fallback(r)` | 已交回系统 | r |
| `.failed(r)` | 需要注意 | r |
| `.unavailable(r)` | 控制不可用 | r |

并发规则：`select`、`confirmInstall`、`uninstallHelper` 开始时若 `isBusy` 为 true 就直接返回，否则置 true、结束（含抛错路径）时置 false；`refresh` 在 `isBusy` 为 true 时跳过本次。

**状态映射 `status(for:mode:)`**

| 助手 state | ControlStatus |
|---|---|
| `.automatic` | `.automatic` |
| `.applying` | `.applying(mode)` |
| `.holding(t)` | `.controlling(mode, t)` |
| `.fallback(r)` | `.fallback(r)` |
| `.failed(r)` | `.failed(r + " 建议重启 Mac。")` |
| `.unsupported(r)` | `.unavailable(r)` |

`reply.protocolVersion != FanHelper.protocolVersion` 时，helper 设为 `.outdated`。

**`checkHelper()`**
- 查 `installer.status()`：`.notInstalled` 和 `.outdated` 原样对应。
- `.installed` 时发送 `.status`：成功则 helper 为 `.ready`，并更新 status；失败则 helper 为 `.unreachable`，status 为 `.unavailable("无法连接后台助手。请在「系统设置 › 通用 › 登录项与扩展」中允许「折扇」在后台运行。")`。

**`select(mode, presets)`**（正在退出时忽略）
- **`.automatic`**：
  1. `mode = .automatic` 并持久化。
  2. helper 为 `.ready` 时发送 `.automatic` 并映射回复；否则 status 为 `.automatic`。
- **非自动模式**：
  1. 机型不是 `FanController.supportedModel` 时，`message = "此 Mac 暂不支持风扇控制，监测功能不受影响。"`，返回。
  2. `targets(for:presets:)` 为 nil 时，`message = "当前读不到风扇转速范围，暂时无法切换。"`，返回。
  3. helper 为 `.notInstalled`、`.outdated` 或 `.unreachable` 时，设 `installRequest = InstallRequest(mode:)`，返回。
  4. 发送 `.fixed(targets)`。
     - 回复 `error == nil`：`mode = mode` 并持久化，`message = nil`，映射 status，记住 `lastFixedTargets` 和发送时的 connectionGeneration。
     - 回复带 error：mode 不变，`message = error`，按回复映射 status。
     - 发送抛错：helper 为 `.unreachable`，`message` 为错误文字。

**`confirmInstall`**
1. helper 设为 `.installing`。
2. `try await installer.install()`；失败时 `message = 错误`，`installRequest = nil`，再 `checkHelper()`，返回。
3. 成功后 `checkHelper()`；如果 helper 为 `.ready`，取出 `installRequest?.mode`，置 `installRequest = nil`，然后 `select` 这个模式。

登录启动开关不在 PanelState 里处理，由安装面板调用 `LaunchAtLoginController.setEnabled(true)`。

**`uninstallHelper`**
1. helper 为 `.ready` 时先发送 `.automatic`。
2. `try await installer.uninstall()`。
3. 成功后 `mode = .automatic` 并持久化，再 `checkHelper()`。

**`refresh`**（每次采样后调用）
- helper 为 `.ready`：
  - 发送 `.status` 并映射。
  - 同时满足以下条件时，重发 `.fixed(lastFixedTargets)`（助手重启后的自动恢复）：connectionGeneration 已变化、`mode` 不是 `.automatic`、回复 state 为 `.automatic`、`lastFixedTargets` 不为 nil。
  - 发送失败：按 `checkHelper` 的规则进入 `.unreachable`。
- helper 为 `.unreachable`：每 10 s 最多调用一次 `checkHelper()`。

**`resumeAtLaunch`** 只执行一次，在第一次拿到含风扇的快照后：
- `mode != .automatic` 且 helper 为 `.ready`：调用 `select(mode, presets)`，不弹任何对话框。
- helper 不可用：status 设为 `.unavailable("需要安装后台助手才能恢复上次的模式。")`，不弹安装面板。

**`restoreForQuit`**
- 进入 quitting 状态。
- helper 为 `.ready` 且 status 为 applying／controlling 时，返回一个 Task：发送 `.automatic`；回复 state 为 `.automatic` 则返回 nil，否则返回原因；超时或抛错时返回错误文字。
- 其他情况返回 `Task { nil }`。
- 退出时**不**修改持久化的 `mode`。

`keepOpenAfterFailedQuit` 退出 quitting 状态。

**5. `AppDelegate`。**
- 替换与删除：
  - `controlClient` 换成 `FanHelperClient()`，`state = PanelState(client: helperClient, installer: LiveHelperInstaller())`。
  - 删除 `confirmApply` 及其 NSAlert、私有 `restore()`、willSleep 观察者、`releaseAuthorizationForQuit` 调用。
  - `AppActions` 删除 `requestApply` 和 `restore` 两个字段；视图直接调用 PanelState，presets 取自 FanControlDraft。
- 启动：在 `applicationDidFinishLaunching` 中执行 `Task { await state.checkHelper() }`。
- 采样循环：
  - 每次采样后执行 `await state.refresh(presets: draft.presets)`。
  - 第一次得到 `.available` 且非空的风扇时，执行 `await state.resumeAtLaunch(presets: draft.presets)`。
- 退出：`applicationShouldTerminate` 保留原有的保持打开／仍然退出逻辑。
  - 文案改为「无法确认风扇已交回系统」和「\(failure)\n建议重启 Mac，不要继续增加负载。」。
  - 删除 `controlClient.releaseAuthorizationForQuit()`。
- 状态栏 tooltip：在控制时为「折扇 · Fanfold — 正在控制风扇」，否则为「折扇 · Fanfold」。

**6. 风扇控制页（`FanControlView.swift` 重写）。** 删除以下全部内容，以及 `CountdownText`：
- `ControlModeCard`
- `BoostLevelsCard`／`BoostLevelTile`
- `FixedRPMCard`
- `PresetSection`／`PresetRow`
- `SafetyNote`／`SafetyDetails`

`TileButtonStyle`／`TileButtonAppearance` 此时不再有使用者，一并删除。

页面从上到下：
1. **PageHeader**：「风扇控制」，副标题「型号 · N 台风扇」，trailing 为控制状态标题（折扇在控制时为 heat）。
2. **提示行**（按条件显示，按下表从上到下取第一条满足的，只显示这一条；文字 `.callout`，按钮为 `SoftButtonStyle`）：

   | 条件 | 文字 | 按钮 |
   |---|---|---|
   | 机型不支持 | 「此 Mac（型号）暂不支持风扇控制，监测功能不受影响。」 | — |
   | helper 为 `.notInstalled`／`.outdated` | 「切换风扇模式需要安装后台助手，只需输入一次密码。」（outdated 时为「折扇已更新，需要更新后台助手（输入一次密码）。」） | 「安装后台助手…」／「更新后台助手…」，点击后设 `installRequest` |
   | `.unreachable` | 无法连接文案（同 `checkHelper`） | 「打开登录项设置」、「重新安装…」 |
   | status 为 `.fallback(r)` | r | 「重新应用」：`select(state.mode)` |
   | status 为 `.failed(r)` | r，alarm 色 | — |
   | `message` 非空 | message | — |

3. **SectionHeader「模式」**，下面每个模式一行 `ModeRow`（Button，RowButtonStyle）：
   - 行首：选中（`state.mode == 该模式`）时为 heat 色 SF Symbol `largecircle.fill.circle`，否则为 faint 色 `circle`。
   - 标题：`.body`。
   - 右侧说明：元信息字体；该行正处于 applying 时换成 mini 尺寸的 ProgressView。
   - 点击：`Task { await state.select(该模式, presets: draft.presets) }`。
   - 禁用：机型不支持、helper 为 `.installing`、或 `state.isBusy` 时。

   各行顺序与说明：

   | 行 | 说明 |
   |---|---|
   | 系统自动 | macOS 根据温度和负载调节 |
   | 均衡 | 50% · 5,100 / 5,100 RPM（按 `BoostLevel.targets` 实时计算；范围未知时为「—」） |
   | 强劲 | 75% · … |
   | 全速 | 100% · … |
   | 每个预设一行 | 各风扇目标；不匹配当前风扇时为「与当前风扇不匹配」并禁用 |
   | 自定义 | 当前自定义目标，或「设定每台风扇的固定转速」 |

   预设行的 `contextMenu`：
   - 「重命名…」：打开一个只有名称字段的 sheet，用 `renamePreset` 保存，空名或重名时在 sheet 内显示错误。
   - 「用自定义值更新」：`updatePreset`。
   - 「删除」：`deletePreset`；如果删的正是当前模式，先 `select(.automatic)`。

   点「自定义」只展开编辑器、不发送；`state.mode` 已是 `.custom(t)` 时调用 `draft.loadDraft(from: t)`。
4. **分区线，然后自定义编辑器**（「自定义」展开，或当前 mode 为 `.custom` 时显示）：
   - SectionHeader「自定义」。
   - 每台风扇一行 `FanTargetRow`：
     - 「风扇 N」，元信息「实测 X RPM」。
     - Slider：范围为 `FixedRPMPresetEditing.range`，步长 100。
     - 宽 80 的 `AccessibleDraftTextField`，后缀「RPM」，保留原无障碍标签和提示。
     - 非法输入时显示「请输入 X–Y 的整数」，alarm 色。
     - 删除「低于可验证…」警告。
   - Toggle「同步所有风扇」（`draft.setSyncAllFans`）。
   - 按钮「应用」（`.borderedProminent`）：`select(.custom(targets))`，`validatedTargets` 为 nil 时禁用。
   - 按钮「存为预设…」：打开名称 sheet，用 `savePreset(named:fans:)` 保存。
5. **页脚**：`.caption` 文字「切换立即生效。退出折扇、Mac 睡眠或芯片温度过高时，风扇会交回系统自动。」，加 `InfoPopoverButton("说明")`。弹出内容四条：
   - 设定的是固定转速，可在最低到最高之间任选。
   - 后台助手每秒检查一次。系统热压力升高，或芯片温度持续 5 秒达到 95 °C 时（风扇已接近最高转速时除外），会交回系统自动。
   - 风扇模式被系统或其他风扇软件改动时，会重新设定一次；一分钟内再被改动就交回系统。
   - 目前只支持 Mac17,9，其他机型只提供监测。

**7. 安装面板。** 新建 `Sources/SereinFan/HelperInstallSheet.swift`，由 `MainWindowView` 用 `.sheet(item: $state.installRequest)` 呈现。

- 标题：「安装后台助手」
- 正文三段：
  - 折扇会以管理员身份安装一个后台助手，由它切换风扇模式。安装时输入一次密码，之后开机和切换都不再需要。
  - 退出折扇、Mac 睡眠或芯片温度过高时，后台助手会把风扇交回系统自动。
  - 随时可以在「设置 › 后台助手」中卸载。
- Toggle「登录时自动打开折扇」，默认开。
- 按钮：
  - 「取消」：`installRequest = nil`。
  - 「安装…」：先在开关打开时调用 `LaunchAtLoginController.setEnabled(true)`，然后 `await state.confirmInstall(presets:)`。

**8. 设置页新增 Section「后台助手」**，放在「通知」和「关于」之间。
- `LabeledContent("状态")` 的文字：

  | helper | 文字 |
  |---|---|
  | checking | 正在检查… |
  | notInstalled | 未安装 |
  | outdated | 需要更新（折扇已更新） |
  | unreachable | 已安装，但无法连接 |
  | ready | 已安装，正在运行 |
  | installing | 正在安装… |

- 主按钮：notInstalled 为「安装…」；outdated 为「更新…」；unreachable 和 ready 为「重新安装…」。点击后设 `installRequest = InstallRequest(mode: state.mode)`，进入安装面板。
- 「卸载…」：helper 不是 notInstalled 时显示，role destructive。先弹 `confirmationDialog`：
  - 标题「卸载后台助手？」
  - 消息「风扇会交回系统自动；之后切换到非自动模式需要重新安装并输入密码。」
  - 确认按钮「卸载…」：执行 `await state.uninstallHelper()`。
- unreachable 时显示「打开登录项设置」，调用 `SMAppService.openSystemSettingsLoginItems()`。
- footer：「后台助手以管理员身份运行，只负责切换风扇模式。」

**9. 弹出面板控制区。** 替换 `QuickControl` 和页脚的「使用系统自动转速」按钮。
- 分段 Picker：标签「风扇模式」，selection 类型为 `FanMode?`，选项「自动」「均衡」「强劲」「全速」，tag 分别为 `Optional(FanMode.automatic)` 和 `Optional(FanMode.boost(level))`。
  - 绑定的 get：mode 是这四种之一时返回它；否则返回 nil（不选中任何一段）。
  - set：新值为 nil 时忽略；否则执行 `Task { await state.select(新值, presets: draft.presets); if state.installRequest != nil { actions.showMainWindow(.fanControl) } }`，由主窗口弹出安装面板。
- 右侧 Quiet 链接「更多…」，打开主窗口的风扇控制页。
- 下方一行 `.caption`：「当前：模式标题 · 状态说明」。

**10. 其他引用迁移。** 以下各处凡引用 `controlMode`、`isSystemAutomatic`、`allowsRestore`、`controlMessage`、`overrideDeadline`，一律改用 `state.status.title`／`detail`／`isFanfoldControlling`：
- 概览状态行：控制中时加 Soft 按钮「切回自动」，即 `select(.automatic)`。
- 统计行的「风扇模式」。
- 侧边栏页脚：控制中时加 Quiet 按钮「切回自动」。

**11. 测试。**
- 删除 `ControlModeTests.swift`。
- 重写 `PanelStateTests.swift`：用 `FakeHelperClient`（记录请求、可预设回复或错误、可改 generation）、`FakeInstaller` 和临时 `UserDefaults(suiteName:)`。断言：
  1. helper 为 notInstalled 时选「全速」：只设置 `installRequest`，不发任何请求。
  2. helper 为 ready 时选「全速」：发送 `.fixed([0: 7800, 1: 7800])`（风扇范围 2317…7826）；`lastMode` 持久化为 `.boost(.full)`；回复 `.holding` 时 status 为 `.controlling`。
  3. 选自动：发送 `.automatic`，持久化 `.automatic`。
  4. 回复带 error：mode 保持原值，`message` 等于 error。
  5. 持久化 `.boost(.balanced)` 时 `resumeAtLaunch`：helper 为 ready 时发送 `.fixed`；为 notInstalled 时不发送、不设 `installRequest`，status 为 `.unavailable`。
  6. 回复为 `.fallback`：status 为 fallback 且 mode 不变；再次 `select(同模式)` 会重新发送。
  7. `restoreForQuit`：回复 `.automatic` 时 Task 返回 nil；回复 `.failed` 或抛错时返回错误文字；持久化的 mode 不变。
  8. generation 变化且回复为 `.automatic` 时，`refresh` 重发上次的 `.fixed`。
  9. 安装成功后自动选中待选模式。
- `BoostLevelTests`：
  - 保留并改写目标取整、钳制和 `mapped` 的断言，以及同步草稿的断言（改用新的预设 API）。
  - 删除所有 blocker、headroom、spinning 断言。
  - 新增 `targets(for:)` 在任一范围未知时返回 nil。
- 新增 `LegacyMigrationTests.swift`：用两个临时 suite 验证：
  - 复制映射键
  - 不覆盖新键已有的值
  - 不迁移 `highTemperatureAlert.enabled`
  - 设置 doneKey 后再次调用不再复制

## Critical files & anchors

- `Sources/MistCore/FanOverride.swift`：要拆进 FanController 的部分在 `readLimits`／`readSpeeds`／`requireMode`／`release`／`liveIO`。按步骤 3 删除的规则在 `requireHeadroom`（约第 410–425 行）和 `requireConditions` 的 30／75 °C（约第 360–380 行）。
- `Sources/MistCore/FanSession.swift`：`workerPath()`（约第 216–229 行）的路径检查迁到 HelperInstallation。`launchWorker`／`makeFanAuthorizationSession` 的授权调用顺序是安装器的参照，之后整个文件删除。
- `Sources/CSMC/FanSessionSupport.c`：`CSMCFanValidateExecutable`、`CSMCFanAuthorize`、`CSMCFanLaunchWorker`（约第 110–117 行，参数固定为 `--fan-worker`）、`CSMCFanVerifyWorker` 改名并通用化。
- `Sources/SereinFan/AppDelegate.swift`：以下位置按步骤 1、2、5 修改：
  - 采样循环（约第 135–151 行）
  - `updateStatusItem`（约第 169–188 行）
  - `confirmApply`（约第 336–349 行）
  - willSleep（约第 92–95 行）
  - 退出流程（约第 357–379 行）
- `Sources/SereinFan/PanelState.swift`：整体重写。`PanelStateTests.swift` 中的 `ControlledFanClient`（约第 333–404 行）可参照写法改成 `FakeHelperClient`。

## Verification

工作目录为仓库根。如果旧版仍在运行，先正常退出：`osascript -e 'quit app id "com.serein.mistwhisper"'`，然后 `rm -rf .build/Mistwhisper.app`。

**1. 构建、测试与改名检查。**
- `swift build` 成功；`swift test` 全部通过，其中包括 FanControllerTests 第 1–10 条、PanelStateTests 第 1–9 条、LegacyMigrationTests。
- 步骤 1 的 `rg` 判据命令无输出。

**2. 图标。**
- `swift run IconRenderer Resources/AppIcon.icns` 退出码为 0。
- `iconutil -c iconset Resources/AppIcon.icns -o /tmp/fanfold.iconset && ls /tmp/fanfold.iconset | wc -l` 输出 10。

**3. 打包。**
- `sh Scripts/build-app.sh` 输出 `.build/Fanfold.app`。
- `codesign --verify --deep --strict .build/Fanfold.app` 通过。
- `codesign -dv .build/Fanfold.app/Contents/Library/LaunchServices/com.serein.fanfold.helper 2>&1 | grep 'Identifier=com.serein.fanfold.helper'` 有匹配。
- `/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' .build/Fanfold.app/Contents/Info.plist` 输出 `com.serein.fanfold`；`… 'Print :CFBundleIconFile' …` 输出 `AppIcon`。

**4. 只读行为不变。** `swift run SereinFan --diagnostics` 仍输出型号、温度、风扇、功耗、CPU 和传感器列表，不写硬件。

**5. 界面验收**（只读，不点任何模式、应用、安装或卸载按钮）。
- 启动：`open .build/Fanfold.app`。
- 截图：用 eval `computer` 截主窗口四个页面（暗色），保存为 `artifacts/ui/fanfold-<page>-dark.png`。
- 浅色模式：执行 `defaults write com.serein.fanfold NSRequiresAquaSystemAppearance -bool YES` 后重启 App，再截一遍，保存为 `…-light.png`；截完执行 `defaults delete com.serein.fanfold NSRequiresAquaSystemAppearance`。
- 弹出面板：按 `.omp/AGENTS.md` 的 agent-desktop 流程打开一次，快照中应能找到「折扇」「温度」「系统热压力」「风扇实际转速」「退出折扇」和分段控件「风扇模式」。
- 逐项检查：
  - 没有彩色图标方块、渐变、发光胶囊或卡片阴影。
  - 琥珀色只出现在温度标记和曲线，以及 ≥ 80 °C 的数值上。
  - 概览统计行没有迷你曲线。
  - Dock 和 Finder 里的图标是纸色圆角方形上的墨色折扇，没有外层灰色底板。

**6. 实机后台助手**（会写 SMC、需要管理员密码：开始前必须当面征得用户同意，并由用户本人输入密码）。
1. 初始状态：`launchctl print system/com.serein.fanfold.helper` 报告找不到服务。
2. 在风扇控制页选「全速」，弹出安装面板，点「安装…」，由用户输入密码。之后：
   - `ls -l /Library/PrivilegedHelperTools/com.serein.fanfold.helper` 显示 root wheel、`-rwxr-xr-x`。
   - `plutil -p /Library/LaunchDaemons/com.serein.fanfold.helper.plist` 含 `--client-requirement`。
   - 20 s 内，`swift run SereinFan --smc-diagnostics` 显示 F0md 和 F1md 均为 1，F0Tg 和 F1Tg 均为 7800。
   - 页面状态为「全速」，heat 色。
3. 选「均衡」：不再要求密码，Tg 变为 5100。选「系统自动」：F0md、F1md 为 0。
4. 选「全速」后按 ⌘Q：3 s 内 F0md、F1md 为 0。
5. 重新打开同一构建的 App：不要求密码，自动恢复「全速」。（若中间重新构建过，ad-hoc 签名的 cdhash 会变，设置页显示「需要更新」并要求一次密码，属预期。）
6. `kill -9 <App pid>`：3 s 内 F0md、F1md 为 0。
7. 可选，需用户操作：
   - 开机自启时，重启并登录后自动恢复，不要求密码。
   - `pmset sleepnow` 唤醒后 10 s 内恢复全速。
8. 在「设置 › 后台助手」点「卸载…」并确认，由用户输入密码。之后 `launchctl print` 找不到服务，两个文件都已删除，风扇为自动。

## Assumptions & contingencies

- **助手装法与重新授权**：用户已接受。因本机没有签名身份，采用传统 LaunchDaemon 加 `AuthorizationExecuteWithPrivileges` 的一次性安装。ad-hoc 签名下，每次重新构建 App 都会改变 `cdhash`，设置页会显示「需要更新」，需再输一次密码。日后有 Developer ID 时只需替换 `HelperInstallation`，XPC 协议和后台助手不用改。
- **`@objc package protocol` 无法编译时**：把 `FanHelperXPC` 和 `FanHelper` 改为 `public`，其余不变。
- **后台助手读不到 HID 温度时**（`log show --last 5m --predicate 'subsystem == "com.serein.fanfold"'` 中出现 `temperature unavailable`）：不改代码。控制器在读不到温度时只依赖热压力保护，这是步骤 3 已定的规则；README 需注明这一点。
- **`launchctl bootstrap` 失败时**：例如返回「Input/output error」，安装器会把 stderr 原样传回 App 显示，不尝试其他提权方式。
- **图标被系统放进灰色底板时**：用 `sips -g pixelWidth -g hasAlpha` 检查 1024 图是否为透明画布；再确认磁贴路径用的是 `RoundedRectangle(cornerRadius: 185.4, style: .continuous)`，且描边经过裁剪。仍被装进底板时，在 README 记录现象，不改为非方形图标。
- **折扇标志在 16 pt 下难以辨认时**：只调整状态栏模板图——去掉两根边骨、扇面缝隙从 3° 改为 4°——不改 App 图标。
