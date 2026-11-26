# 构建与发布

折扇有两个版本，由同一份源码在编译期区分（Swift 条件 `APP_STORE`）：

|版本|bundle id|产物|内容|
|---|---|---|---|
|官网版（direct）|`com.serein.fanfold`|`.build/Fanfold.app`|监测；风扇控制（Pro，14 天试用）与后台助手；Sparkle 自动更新。Developer ID 签名、公证，Hardened Runtime。|
|App Store 版（appstore）|`com.serein.fanfold.appstore`|`.build/Fanfold-AppStore.app`|只做监测；App Sandbox；不含助手、安装器、许可证和 Sparkle。|

发布、签发证书和硬件写入各需遵守 [工程边界](../.omp/RULES.md) 的单独授权要求。不要把凭证或签名私钥放进仓库。Info.plist 中的版本字段本身不证明该版本已经发布。

## 本地构建

```sh
sh Scripts/build-app.sh [debug|release] [direct|appstore]   # 默认 release direct
```

- `Resources/Info.plist` 是两版共用的键：版本号、版权、`LSApplicationCategoryType`（工具）、开发语言 `zh-Hans` 和 `CFBundleLocalizations`（zh-Hans、en）等。`Resources/Localization` 中的应用翻译随两个版本打包，`Scripts/check-localization.sh` 检查翻译覆盖。脚本再合并 `Resources/Info-Direct.plist`（bundle id 与 Sparkle 的 `SUFeedURL`、`SUPublicEDKey`、`SUEnableAutomaticChecks`、`SUEnableSystemProfiling`）或 `Resources/Info-AppStore.plist`（bundle id 与 `ITSAppUsesNonExemptEncryption`）；版本文件只能新增键，重复的键会让构建失败。发版前修改 `Resources/Info.plist` 的 `CFBundleShortVersionString` 和 `CFBundleVersion`；App Store 与 Sparkle 都要求 `CFBundleVersion` 递增。
- App Store 版用 `-Xswiftc -DAPP_STORE -Xcc -DAPP_STORE` 编译，Swift 与 C 代码都能用 `APP_STORE` 排除（C 用 `#ifndef APP_STORE`）；它在独立的 `.build/appstore` 中构建，链接时用 `-dead_strip_dylibs` 去掉没有用到的 Sparkle。脚本拒绝 bundle 里没有嵌入的 `@rpath` 库，所以 App Store 版若仍链接 Sparkle 会构建失败。排除的代码：助手协议、XPC 客户端、安装器与 `--install-helper` 分支、`FanController` 的控制与 SMC 写入路径（`SMCConnection.write`、C 的 `CSMCWrite`）、`PrivilegedLaunch.c`、App 中与助手有关的类型和界面（安装面板、设置页「后台助手」、菜单栏的模式切换），以及许可证和 Sparkle。`swift build` 不带 `--product` 时也会构建助手目标，它在 App Store 条件下只编译为立即退出的空壳。
- 组装在临时目录中完成，签名并通过 `codesign --verify --deep --strict` 后才替换 `.build/<名称>.app`；正在运行的旧副本保留自己的文件。SwiftPM 写入的指向本机工具链和构建目录的绝对 rpath 会被删除。release 构建还会去掉可执行文件的调试映射和局部符号（其中含本机构建路径），对应的 dSYM 放在 `.build/<名称>.dSYMs`。
- `FANFOLD_ARCHS="arm64 x86_64"` 构建通用二进制，发布脚本默认如此；Intel Mac 只提供监测。
- 官网版把 Sparkle.framework 放进 `Contents/Frameworks`（去掉沙盒专用的 XPC 服务和头文件），并附带 `Contents/Resources/Sparkle-LICENSE.txt`。
- 两个版本在签名前都生成 App Intents 元数据（`Scripts/build-intents-metadata.sh`，写入 `Contents/Resources/Metadata.appintents`），并嵌入小组件扩展（`Scripts/build-widget.sh`，`Contents/PlugIns/FanfoldWidget.appex`，沙盒、Hardened Runtime，按 `FANFOLD_ARCHS` 构建）。小组件经 app group 读取 App 写入的读数；构建脚本把小组件需要的宿主授权（app group，App Store 版还有沙盒）并入宿主的签名授权，不在 bundle 里留下授权文件。app group 的选择：
  - 有 Team ID 时为 `<TEAMID>.com.serein.fanfold`。Team ID 取 `FANFOLD_TEAM_ID`，未设置时取描述文件的团队，或签名身份名末尾的 `(TEAMID)`。
  - 本地签名（自签名或 ad-hoc）的官网版没有 Team ID，默认使用仅供开发的 `group.com.serein.fanfold.localdev`（`FANFOLD_LOCAL_WIDGET_GROUP=1`，可设为 `0` 关闭）。它不能用于分发。
  - 本地构建的 App Store 版没有 app group：小组件可以安装，但不显示实时读数。
- App Store 版签名后运行 `Scripts/check-appstore-app.sh`：App 与扩展的可执行文件中不得出现助手的安装参数和标签、`AuthorizationExecuteWithPrivileges`、`CSMCLaunchPrivileged`、`CSMCWrite`、Sparkle 的 `SPUUpdater` 和许可证前缀；bundle 中不得有 `Contents/Library`、`Contents/Frameworks` 和 Sparkle 的 Info.plist 键；App 与小组件都必须沙盒化。任一项不符，构建失败。

验证：

```sh
swift test
codesign --verify --deep --strict .build/Fanfold.app
codesign -d --entitlements - .build/Fanfold.app
codesign --verify --deep --strict .build/Fanfold-AppStore.app
codesign -d --entitlements - .build/Fanfold-AppStore.app
sh Scripts/check-appstore-app.sh .build/Fanfold-AppStore.app
```

CI（[工作流](../.github/workflows/ci.yml)）运行测试，并以 ad-hoc 签名构建、检查两个版本；它不启动 GUI、不调用授权流程、不碰钥匙串、不写硬件。本地自签、ad-hoc 和 CI 产物都不是 Developer ID 签名、公证或可分发性证明。将自动化结果与实际 GUI、硬件、授权和恢复验证分别记录，没有完成的检查明确标为未验证。

## 签名与 Hardened Runtime

所有可执行文件都以 `--options runtime` 签名（公证要求）。脚本优先使用 `FANFOLD_SIGN_IDENTITY`；官网版未显式指定时，默认查找钥匙串中第一个有效的 Developer ID Application 身份（设置 `FANFOLD_LOCAL_SIGNING=1` 可跳过此查找）；然后尝试本地自签名身份，最后回退至 ad-hoc（见 [本地签名](#本地签名)）。Developer ID 等显式身份附带安全时间戳。

官网版的 `Resources/Fanfold-Direct.entitlements` 为空：现有功能不需要 Hardened Runtime 例外。依据：

- Hardened Runtime 限制的是 JIT、未签名的可执行内存、`DYLD_*` 环境变量、调试附加、Apple Events 和受保护资源（摄像头、通讯录等）；它不限制授权服务、子进程、Mach 服务查找、IOKit 或钥匙串。
- 安装后台助手：`AuthorizationExecuteWithPrivileges` 以 root 运行 App 自身的可执行文件（`--install-helper`），由它写入文件并调用 `launchctl`。
- App 与助手的 XPC：非沙盒进程查找特权 Mach 服务不需要授权。助手按 designated requirement 校验 App；开启 Hardened Runtime 只增加签名标志，不改变 designated requirement。
- SMC 读写、`IORegisterForSystemPower`、HID 温度（`dlopen` 系统 IOKit 后 `dlsym`）：系统库满足库验证。
- 许可证存在登录钥匙串（传统文件钥匙串；非沙盒应用不需要钥匙串授权）。
- Sparkle.framework 与 App 由同一身份签名，满足库验证（library validation）。

库验证要求框架与进程的 Team ID 相同，而本地自签名和 ad-hoc 签名没有 Team ID。本机实测：开启 Hardened Runtime 的本地官网版启动时，dyld 拒绝加载 Sparkle（`mapping process and mapped file (non-platform) have different Team IDs`）。因此使用本地自签名或 ad-hoc 的官网版额外加 `com.apple.security.cs.disable-library-validation`；未设置 `FANFOLD_SIGN_IDENTITY` 本身并不意味着本地签名，因为脚本会先查找 Developer ID。Developer ID 构建不加；显式身份没有 Team ID 时脚本拒绝产出，`make-release.sh` 也会确认发布签名中没有该例外和 `get-task-allow`。

已验证（2026-11-26，本机）：本地签名的官网版在 Hardened Runtime 下运行 `--diagnostics`，能加载 Sparkle 并输出读数。Developer ID 身份现已准备；其签名构建的启动，以及 Hardened Runtime 下实际安装助手、经 XPC 控制风扇，仍需分别记录实测结果。助手实机验收需要另行授权及管理员密码。

## App Store 版的沙盒读数

`Resources/Fanfold-AppStore.entitlements`：

- `com.apple.security.app-sandbox`。
- `com.apple.security.files.user-selected.read-write`：CSV 导出经 NSSavePanel 保存到用户选择的位置。
- `com.apple.security.temporary-exception.iokit-user-client-class` = `AppleSMCClient`：**临时例外**，App Review 风险见下文。
- 不含 `com.apple.security.network.client`：这一版没有更新器、许可证或其他网络连接，官网链接交给浏览器打开。

实测（2026-11-26，Mac17,9，macOS 27.3）：构建后直接运行 `.build/Fanfold-AppStore.app/Contents/MacOS/SereinFan --diagnostics`。带 app-sandbox 授权的进程从终端启动也会进入沙盒，容器为 `~/Library/Containers/com.serein.fanfold.appstore`。将输出与非沙盒的官网版逐行比对：

|读数|来源|无例外|有 `AppleSMCClient` 例外|
|---|---|---|---|
|型号、系统热压力|sysctl、系统通知|可用|可用|
|芯片 die 等全部 HID 温度传感器|IOHIDEventSystemClient|可用|可用|
|电池（电量、健康度、循环次数、容量、电压、电流、功率、充电状态）与适配器额定功率、电压、电流|IORegistry `AppleSmartBattery`|可用|可用|
|CPU 总体与每核占用、负载、内存、交换、磁盘、网络、GPU|host 统计、sysctl、IORegistry|可用|可用|
|风扇数量、实际转速、系统目标转速|SMC|**不可用**（标为不可用，不报错）|可用|
|整机功耗 PSTR、适配器输入功率 PDTR|SMC|**不可用**|可用|
|`--smc-diagnostics` 的原始 SMC 键|SMC|不可用|可用|

没有例外时，系统日志中只有一类拒绝：`deny(1) iokit-open-user-client AppleSMCClient`。加上例外后读数与官网版一致，也没有其他拒绝。

结论：风扇转速是这一版的核心读数，所以授权文件包含这一项例外，并且只列 `AppleSMCClient` 一个类。App Review 风险：

- 临时例外需要在 App Store Connect 的审核备注中说明用途，例如「只读打开 AppleSMC 以显示风扇转速和整机功耗；App Store 版不写任何 SMC 键」，审核可能要求移除。被拒时删去该键即可，上表「无例外」一列已经验证应用照常运行，只是风扇和功耗显示为不可用。
- 温度读取用的是私有的 `IOHIDEventSystemClient*`（经 `dlsym` 调用）。这与沙盒无关，但可能触发审核准则 2.5.1（非公开 API）；Apple 芯片上没有读取 die 温度的公开 API，`ProcessInfo.thermalState` 只给出热压力。`package-appstore.sh` 打包时会打印这一提醒。
- 未验证：沙盒中的 GUI 行为（登录项、通知、NSSavePanel、小组件 App Group）还没有运行检查。

## 许可证与试用（仅官网版）

- 风扇控制（非自动模式、预设、曲线、自动规则）需要 Pro，监测免费。首次尝试控制风扇时开始 14 天试用。App Store 版没有这部分代码，`ProAccess.state` 恒为 `.notApplicable`。
- 应用内「购买」链接目前仅打开网站，尚未接入收款或自动交付许可证；不要将其描述为已可购买。正式销售前由账号持有人落实收款、交付、退款和支持流程。
- 许可证文本为 `FANFOLD1-<payload>.<signature>`，两段都是无填充 base64url。payload 是 JSON `{"email", "id", "issued", "name"}`；签名为 Ed25519（CryptoKit `Curve25519.Signing`），覆盖 payload 的原始字节。粘贴时的空白和换行会被忽略。格式实现在 `Sources/LicenseCore`：App 只验证，签发只在 `LicenseTool` 中进行。
- App 内嵌公钥 `ProAccess.publicKey`（`Sources/SereinFan/LicenseAccess.swift`）。私钥不进仓库，保存在维护者 Mac 的 `~/Library/Application Support/Fanfold/license-signing/license-signing.key`（目录 700，文件 600）；同目录还有公钥 `license-signing.pub` 和仓库主人的许可证 `owner.license`。**务必离线备份私钥**：丢失后无法再签发与已发行版本匹配的许可证。更换密钥对必须同时更新 App 内的公钥，旧许可证随之失效。
- 存储位置：登录钥匙串中的通用密码项，service 为 `com.serein.fanfold.license`；account `license` 存许可证文本，`trial` 存试用记录。删除这些项会重置试用，离线试用无法完全防止这一点。
- 试用记录为 `{used, lastSeen}`。已用时间只在时钟前进时累计；把时钟调回去只会让 `lastSeen` 移到新的读数，已用时间不减少，之后照常累计。记录每小时写回一次，检测到回拨时立即写回。记录存在但读不出（例如由签名不同的构建创建、用户拒绝了访问）时按「试用已结束」处理。
- 本地开发：钥匙串项的访问控制绑定创建它的代码签名。换签名身份后（ad-hoc 每次重建都会换），首次读取会弹出钥匙串授权对话框；Developer ID 发布版之间不受影响。

```sh
DIR="$HOME/Library/Application Support/Fanfold/license-signing"
swift run LicenseTool keygen "$DIR"     # 只在还没有密钥时运行；不会覆盖已有文件
swift run LicenseTool issue --key "$DIR/license-signing.key" --name "<姓名>" --email "<邮箱>" > <许可证文件>
swift run LicenseTool verify --public-key "$(cat "$DIR/license-signing.pub")" <许可证文件>
```

`issue` 拒绝权限宽于 600 的私钥文件，并在输出前用对应公钥自检。

## Sparkle（仅官网版）

- 依赖：Sparkle 2.10.1（2026-10-25 发布），`Package.swift` 以 `exact:` 固定。来源是 <https://github.com/sparkle-project/Sparkle> 的 SwiftPM 二进制包 `Sparkle-for-Swift-Package-Manager.zip`，其校验和由 Sparkle 的 `Package.swift` 固定，解析结果记录在 `Package.resolved`。
- 许可证：Sparkle 本体为 MIT；其 LICENSE 还包含随附组件的许可：bsdiff 与 SUSignatureVerifier 为 BSD 2-clause，sais-lite 为 MIT，ed25519 为 zlib。全文随 App 发布在 `Contents/Resources/Sparkle-LICENSE.txt`。
- `Sources/SereinFan/Updater.swift` 封装 `SPUStandardUpdaterController`，提供「检查更新…」菜单项和自动检查开关。`SUEnableAutomaticChecks` 默认开启，每天请求一次 appcast。Sparkle 可选的系统概况（机型、CPU、内存等）不发送：`SUEnableSystemProfiling` 为 false，`Updater` 还会在更新器启动前把 `sendsSystemProfile` 设为 false，覆盖任何旧偏好。请求本身仍会让 GitHub 看到 IP 地址和 User-Agent（应用名、版本与 Sparkle 版本）。
- Feed 为 `https://github.com/Serein-Zhang/SereinFan/releases/latest/download/appcast.xml`，即最新正式 Release 附带的 `appcast.xml`。预发布和草稿都不算 latest。
- EdDSA 密钥已用 `generate_keys --account fanfold` 生成。私钥只在维护者 Mac 的登录钥匙串中（service `https://sparkle-project.org`，account `fanfold`），公钥写在 `Resources/Info-Direct.plist` 的 `SUPublicEDKey`。备份：`.build/artifacts/sparkle/Sparkle/bin/generate_keys --account fanfold -x <文件>`；在另一台 Mac 上用 `-f <文件>` 导入。备份文件与私钥同等保密。丢失私钥后，已安装的版本将无法验证新的更新。

## 官网版发布（Developer ID、公证、Sparkle）

当前维护机已准备 Team ID `5NVURXBRZM` 的 Developer ID Application 身份、公证钥匙串 profile `fanfold-notary`，以及 Sparkle account `fanfold`。发布前确认对应私钥可用、Sparkle 公钥与 `Resources/Info-Direct.plist` 匹配；不要在仓库保存或输出凭据。证书或凭据需重建时才另行办理，不要重复签发。

每次发布：

1. 更新 `Resources/Info.plist` 的版本号和 [变更记录](../CHANGELOG.md)，并提交。
2. 运行：

   ```sh
   FANFOLD_DEVELOPER_ID="Developer ID Application: SHUO ZHANG (5NVURXBRZM)" \
   FANFOLD_NOTARY_PROFILE=fanfold-notary sh Scripts/make-release.sh
   ```

   脚本先检查证书、公证凭据、Sparkle 私钥与 `SUPublicEDKey` 一致、工作区没有未提交的改动、输出目录尚不存在，任何一项不满足都报错退出。随后构建通用二进制，检查签名（Developer ID、安全时间戳、Hardened Runtime、没有本地例外），公证并 staple App，生成 Sparkle 更新包 `dist/<版本>/updates/Fanfold-<版本>.zip`，保存与之匹配的 `dist/<版本>/Fanfold-<版本>-dSYMs.zip`（用于符号化崩溃报告，不要上传），制作、签名、公证并 staple `dist/<版本>/Fanfold-<版本>.dmg`，最后用 `generate_appcast` 生成带 EdDSA 签名的 `appcast.xml`。
3. 发布单独进行：脚本最后打印 `gh release create v<版本> …`，上传 dmg、zip 和 appcast.xml。Release 必须是正式版（非预发布），feed URL 才会指向它。

## App Store 发布

当前 App Store Connect App ID 为 `6839734200`，商店英文名为 `Fanfold: Mac Temperature`。维护机已准备 Apple Distribution 和 Mac Installer Distribution 身份，以及两个 Mac App Store 描述文件，位于 `~/Library/Application Support/Fanfold/apple-signing/`。API 客户端 `Scripts/asc.py` 从该目录读取本机凭据；例如只读查询可运行 `python3 Scripts/asc.py get /v1/apps/6839734200`。该客户端不会代替上传或审核提交；不要提交、复制或输出密钥。

每次提交：

```sh
FANFOLD_APPSTORE_IDENTITY="Apple Distribution: SHUO ZHANG (5NVURXBRZM)" \
FANFOLD_APPSTORE_INSTALLER_IDENTITY="3rd Party Mac Developer Installer: SHUO ZHANG (5NVURXBRZM)" \
FANFOLD_APPSTORE_PROFILE="$HOME/Library/Application Support/Fanfold/apple-signing/Fanfold_AppStore.provisionprofile" \
FANFOLD_APPSTORE_WIDGET_PROFILE="$HOME/Library/Application Support/Fanfold/apple-signing/Fanfold_AppStore_Widget.provisionprofile" sh Scripts/package-appstore.sh
```

脚本检查两个身份和两个描述文件，拒绝开发描述文件和 App ID 不符的描述文件。它把描述文件分别嵌入 App 与小组件的 `Contents/embedded.provisionprofile`，把其中的 application-identifier 与 team-identifier 加进各自的签名授权，以描述文件的团队命名 app group（`<TEAMID>.com.serein.fanfold`），并构建通用二进制。构建时 `Scripts/check-appstore-app.sh` 确认二进制中没有助手、安装器、SMC 写入、Sparkle 或许可证代码的痕迹，否则构建失败，须先用 `#if !APP_STORE` 排除这些代码。最后用 `productbuild` 生成并签名 `dist/<版本>/Fanfold-AppStore-<版本>.pkg`，并把 dSYM 存为 `dist/<版本>/Fanfold-AppStore-<版本>-dSYMs.zip`；这个安装包不带符号，App Store Connect 的崩溃报告需要用它手动符号化。上传使用 Apple 的 Transporter，具体以 Apple 当前文档为准。

### 账号持有人提交前办理

- 在 App Store Connect 完成适用的欧盟《数字服务法》（DSA）交易商身份声明和所需联系信息；是否需要披露及公开哪些信息以 Apple 当前要求和账号持有人实际情况为准。
- 如计划在中国大陆上架，核对并由账号持有人完成 Apple 要求的安全评估及 AIGC 相关声明；本应用不含 AI 生成内容，具体字段及是否适用以提交时的要求为准，不要虚构备案或评估结果。
- 如计划销售付费应用或使用付费服务，先完成付费应用协议、银行账户及税务资料；当前官网购买入口尚未接入收款，不应宣传为可完成购买。
- 核对 App 隐私标签并按当前实现申报「不收集数据」，提供可访问的[隐私说明](../PRIVACY.md)；系统、浏览器及更新服务的网络处理不等同于应用收集数据。
- 准备并上传准确的商店截图、描述、支持链接与版本信息；不把官网版控制能力写成商店版功能。
- 在审核备注中解释 `AppleSMCClient` IOKit 临时例外仅用于只读监测，并披露私有 `IOHIDEventSystemClient*` 温度读取。两者都存在被拒风险，不能保证审核通过；确认实际行为和上文未验证的沙盒 GUI 项后再提交。

上传 pkg、填写声明和资料、提交审核及正式发布均为独立操作，需账号持有人确认并按 Apple 当时的界面和规则完成；本地打包或 API 查询不表示已上传或获批。

## 本地签名

本地自签名身份可使同一证书签名的重建保持稳定的代码身份，通常不必在每次重建后重新安装助手。脚本优先使用 `FANFOLD_SIGN_IDENTITY`；官网版未设置时先查找可用 Developer ID Application 身份，设置 `FANFOLD_LOCAL_SIGNING=1` 可跳过此步。随后若专用钥匙串和密码文件均存在，就解锁钥匙串并查找名为 `Fanfold Local Signing` 的身份（密码不对时报错退出，不会悄悄改用 ad-hoc）；缺少其中任一文件，或钥匙串中没有该身份时，回退到 ad-hoc。换证书或切换签名身份后，需在设置中更新／重新安装助手并输入一次管理员密码。即使身份相同，协议版本变化仍可能要求更新助手。本地签名没有 Team ID，官网版因此关闭库验证，见 [签名与 Hardened Runtime](#签名与-hardened-runtime)。

**先阅读 [安全风险](../SECURITY.md#本地签名身份的风险)。** 下列步骤创建新的自签名证书和私钥，须事先取得证书签发的单独授权；不要在已有同名钥匙串或密码文件时覆盖它们。私钥、密码和导出的 PKCS#12 不得放入仓库或分享；本地密码文件使当前用户的程序可能使用该签名身份。

在 macOS 终端执行以下示例（需要 OpenSSL 和 Python 3）。它创建带 codeSigning 扩展用途的自签名证书，将身份导入专用钥匙串，保留现有搜索列表并授予 `codesign` 访问权限；临时密钥材料在命令结束时删除。

```sh
(
  set -eu
  umask 077
  KEYCHAIN="$HOME/Library/Keychains/fanfold-dev-signing.keychain-db"
  DIR="$HOME/Library/Application Support/Fanfold/dev-signing"
  PASSWORD="$DIR/keychain-password"
  test ! -e "$KEYCHAIN" && test ! -e "$PASSWORD" || {
    echo "钥匙串或密码文件已存在；停止，勿覆盖。" >&2
    exit 1
  }
  mkdir -p "$DIR"
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  openssl rand -hex 32 > "$PASSWORD"
  cat > "$TMP/openssl.cnf" <<'EOF'
[req]
distinguished_name = dn
x509_extensions = signing
prompt = no
[dn]
CN = Fanfold Local Signing
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = codeSigning
subjectKeyIdentifier = hash
EOF
  openssl req -new -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 \
    -config "$TMP/openssl.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem"
  openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -out "$TMP/identity.p12" -passout "file:$PASSWORD"
  security create-keychain -p "$(cat "$PASSWORD")" "$KEYCHAIN"
  security unlock-keychain -p "$(cat "$PASSWORD")" "$KEYCHAIN"
  security import "$TMP/identity.p12" -k "$KEYCHAIN" -f pkcs12 \
    -P "$(cat "$PASSWORD")" -T /usr/bin/codesign
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
    -k "$(cat "$PASSWORD")" "$KEYCHAIN"
  python3 - "$KEYCHAIN" <<'PY'
import shlex, subprocess, sys
keychain = sys.argv[1]
current = shlex.split(subprocess.check_output(
    ["security", "list-keychains", "-d", "user"], text=True))
subprocess.run(["security", "list-keychains", "-d", "user", "-s",
                *([keychain] + [p for p in current if p != keychain])], check=True)
PY
)
```

如系统不信任自签证书导致签名失败，需由用户在钥匙串访问中检查该证书并决定是否将其用于代码签名；不要绕过系统授权或安全提示。可用 `security find-identity -v -p codesigning "$HOME/Library/Keychains/fanfold-dev-signing.keychain-db"` 检查有效身份。脚本在本地签名时会读取密码文件解锁钥匙串；运行环境和当前用户账户必须可信。

不再需要时，先退出使用该身份的应用；在终端移除专用钥匙串、从用户搜索列表中去掉其路径，再删除不再使用的密码文件。删除钥匙串会销毁其中的私钥，无法再使用该身份签名：

```sh
KEYCHAIN="$HOME/Library/Keychains/fanfold-dev-signing.keychain-db"
python3 - "$KEYCHAIN" <<'PY'
import shlex, subprocess, sys
current = shlex.split(subprocess.check_output(
    ["security", "list-keychains", "-d", "user"], text=True))
remaining = [p for p in current if p != sys.argv[1]]
subprocess.run(["security", "list-keychains", "-d", "user", "-s", *remaining], check=True)
PY
security delete-keychain "$KEYCHAIN"
rm -f "$HOME/Library/Application Support/Fanfold/dev-signing/keychain-password"
```

移除身份不会自动卸载已安装的助手；若不再需要助手，请使用应用设置中的卸载入口，或按 [README](../README.md) 手动卸载。后续以其他身份构建并使用控制功能时需重新安装助手。
