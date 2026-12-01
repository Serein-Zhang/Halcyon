# 构建与发布

清晏仅通过官网和 GitHub 直接分发，bundle id 为 `com.serein.halcyon`，本地构建产物为 `.build/Halcyon.app`。应用提供监测、需要 Pro 的风扇控制（含 14 天试用）、后台助手和 Sparkle 自动更新；发行构建使用 Developer ID 签名、公证和 Hardened Runtime。

发布、签发证书和硬件写入各需遵守[工程边界](../../.omp/RULES.md)的单独授权要求。不要把凭证或签名私钥放进仓库。Info.plist 中的版本字段本身不证明该版本已经发布。

## 版本号与标签

- `CFBundleShortVersionString` 使用 `MAJOR.MINOR.PATCH`；主版本表示不兼容变更，次版本表示兼容功能，修订版本表示兼容修复。
- 正式版本使用匹配的 Git 标签 `vX.Y.Z`，例如 `1.2.3` 对应 `v1.2.3`；发布标签不得复用。
- 每次发行递增 `CFBundleVersion`，并满足 Sparkle 对构建版本递增的要求。版本文件与标签策略以[仓库结构规范](../architecture/REPOSITORY.md)为准。

## 本地构建

```sh
sh Scripts/build/build-app.sh [debug|release]   # 默认 release
```

- `Resources/App/Info.plist` 包含 bundle id、版本号、版权、`LSApplicationCategoryType`（工具）、开发语言 `zh-Hans`、`CFBundleLocalizations`（zh-Hans、en）及 Sparkle 公钥和隐私配置。更新源和渠道由构建配置注入，不写死在源码清单里。应用翻译来自 `Resources/App/Localization`，`Scripts/check/check-localization.sh` 检查翻译覆盖。
- 组装在临时目录中完成，签名并通过 `codesign --verify --deep --strict` 后才替换 `.build/<名称>.app`；正在运行的旧副本保留自己的文件。SwiftPM 写入的指向本机工具链和构建目录的绝对 rpath 会被删除。release 构建还会去掉可执行文件的调试映射和局部符号（其中含本机构建路径），对应的 dSYM 放在 `.build/<名称>.dSYMs`。
- `HALCYON_ARCHS="arm64 x86_64"` 构建通用二进制，发布脚本默认如此；Intel Mac 只提供监测。
- 应用把 Sparkle.framework 放进 `Contents/Frameworks`（去掉沙盒专用的 XPC 服务和头文件），并附带 `Contents/Resources/Sparkle-LICENSE.txt`。
- 签名前生成 App Intents 元数据（`Scripts/build/build-intents-metadata.sh`，写入 `Contents/Resources/Metadata.appintents`），并嵌入小组件扩展（`Scripts/build/build-widget.sh`，`Contents/PlugIns/HalcyonWidget.appex`，沙盒、Hardened Runtime，按 `HALCYON_ARCHS` 构建）。小组件经 app group 读取 App 写入的读数；构建脚本把小组件需要的宿主授权并入宿主的签名授权，不在 bundle 里留下授权文件。app group 的选择：
  - 有 Team ID 时为 `<TEAMID>.com.serein.halcyon`，可通过 `HALCYON_TEAM_ID` 指定团队。
  - 本地签名（自签名或 ad-hoc）没有 Team ID，默认使用仅供开发的 `group.com.serein.halcyon.localdev`（`HALCYON_LOCAL_WIDGET_GROUP=1`，可设为 `0` 关闭）。它不能用于分发。
- App Intents 的独立编译使用与 SwiftPM 一致的检出目录包身份（例如 `Halcyon-ui` → `halcyon_ui`），不能把 `-package-name` 写死为产品名；否则跨模块的 `package` 类型不可见。

验证：

```sh
swift test
codesign --verify --deep --strict .build/Halcyon.app
codesign -d --entitlements - .build/Halcyon.app
```

CI（[工作流](../../.github/workflows/ci.yml)）运行测试，并以 ad-hoc 签名构建和检查应用；它不启动 GUI、不调用授权流程、不写硬件。本地自签、ad-hoc 和 CI 产物都不是 Developer ID 签名、公证或可分发性证明。将自动化结果与实际 GUI、硬件、授权和恢复验证分别记录，没有完成的检查明确标为未验证。

## 签名与 Hardened Runtime

所有可执行文件都以 `--options runtime` 签名（公证要求）。脚本优先使用 `HALCYON_SIGN_IDENTITY`；未显式指定时，默认查找钥匙串中第一个有效的 Developer ID Application 身份（设置 `HALCYON_LOCAL_SIGNING=1` 可跳过此查找）；然后尝试本地自签名身份，最后回退至 ad-hoc（见 [本地签名](#本地签名)）。Developer ID 等显式身份附带安全时间戳。

`Resources/App/Halcyon.entitlements` 为空：现有功能不需要 Hardened Runtime 例外。依据：

- Hardened Runtime 限制的是 JIT、未签名的可执行内存、`DYLD_*` 环境变量、调试附加、Apple Events 和受保护资源（摄像头、通讯录等）；它不限制授权服务、子进程、Mach 服务查找、IOKit 或钥匙串。
- 安装后台助手：`AuthorizationExecuteWithPrivileges` 以 root 运行 App 自身的可执行文件（`--install-helper`），由它写入文件并调用 `launchctl`。
- App 与助手的 XPC：非沙盒进程查找特权 Mach 服务不需要授权。助手按 designated requirement 校验 App；开启 Hardened Runtime 只增加签名标志，不改变 designated requirement。
- SMC 读写、`IORegisterForSystemPower`、HID 温度（`dlopen` 系统 IOKit 后 `dlsym`）：系统库满足库验证。
- 许可证存在登录钥匙串（传统文件钥匙串；非沙盒应用不需要钥匙串授权）。
- Sparkle.framework 与 App 由同一身份签名，满足库验证（library validation）。

库验证要求框架与进程的 Team ID 相同，而本地自签名和 ad-hoc 签名没有 Team ID。本机实测：开启 Hardened Runtime 的本地构建启动时，dyld 拒绝加载 Sparkle（`mapping process and mapped file (non-platform) have different Team IDs`）。因此使用本地自签名或 ad-hoc 的构建额外加 `com.apple.security.cs.disable-library-validation`；未设置 `HALCYON_SIGN_IDENTITY` 本身并不意味着本地签名，因为脚本会先查找 Developer ID。Developer ID 构建不加；显式身份没有 Team ID 时脚本拒绝产出，`make-release.sh` 也会确认发布签名中没有该例外和 `get-task-allow`。

已验证（2026-11-26，本机）：本地签名的构建在 Hardened Runtime 下运行 `--diagnostics`，能加载 Sparkle 并输出读数。Developer ID 身份现已准备；其签名构建的启动，以及 Hardened Runtime 下实际安装助手、经 XPC 控制风扇，仍需分别记录实测结果。助手实机验收需要另行授权及管理员密码。

## 许可证与试用

- 风扇控制（非自动模式、预设、曲线、自动规则）需要 Pro，监测免费。首次尝试控制风扇时开始 14 天试用。
- 应用内「购买」链接目前仅打开网站，尚未接入收款或自动交付许可证；不要将其描述为已可购买。正式销售前由账号持有人落实收款、交付、退款和支持流程。
- 许可证文本为 `HALCYON1-<payload>.<signature>`，两段都是无填充 base64url。payload 是 JSON `{"email", "id", "issued", "name"}`；签名为 Ed25519（CryptoKit `Curve25519.Signing`），覆盖 payload 的原始字节。粘贴时的空白和换行会被忽略。格式实现在 `Sources/LicenseCore`：App 只验证，签发只在 `LicenseTool` 中进行。
- App 内嵌公钥 `ProAccess.publicKey`（`Sources/HalcyonCore/LicenseAccess.swift`）。私钥不进仓库，保存在维护者 Mac 的 `~/Library/Application Support/Halcyon/license-signing/license-signing.key`（目录 700，文件 600）；同目录还有公钥 `license-signing.pub` 和仓库主人的许可证 `owner.license`。**务必离线备份私钥**：丢失后无法再签发与已发行版本匹配的许可证。更换密钥对必须同时更新 App 内的公钥，旧许可证随之失效。
- 存储位置：登录钥匙串中的通用密码项，service 为 `com.serein.halcyon.license`；account `license` 存许可证文本，`trial` 存试用记录。删除这些项会重置试用，离线试用无法完全防止这一点。
- 试用记录为 `{used, lastSeen}`。已用时间只在时钟前进时累计；把时钟调回去只会让 `lastSeen` 移到新的读数，已用时间不减少，之后照常累计。记录每小时写回一次，检测到回拨时立即写回。记录存在但读不出（例如由签名不同的构建创建、用户拒绝了访问）时按「试用已结束」处理。
- 本地开发：钥匙串项的访问控制绑定创建它的代码签名。换签名身份后（ad-hoc 每次重建都会换），首次读取会弹出钥匙串授权对话框；Developer ID 发布版之间不受影响。

```sh
DIR="$HOME/Library/Application Support/Halcyon/license-signing"
swift run LicenseTool keygen "$DIR"     # 只在还没有密钥时运行；不会覆盖已有文件
swift run LicenseTool issue --key "$DIR/license-signing.key" --name "<姓名>" --email "<邮箱>" > <许可证文件>
swift run LicenseTool verify --public-key "$(cat "$DIR/license-signing.pub")" <许可证文件>
```

`issue` 拒绝权限宽于 600 的私钥文件，并在输出前用对应公钥自检。

## Sparkle

- 依赖：Sparkle 2.10.1（2026-10-25 发布），`Package.swift` 以 `exact:` 固定。来源是 <https://github.com/sparkle-project/Sparkle> 的 SwiftPM 二进制包 `Sparkle-for-Swift-Package-Manager.zip`，其校验和由 Sparkle 的 `Package.swift` 固定，解析结果记录在 `Package.resolved`。
- 许可证：Sparkle 本体为 MIT；其 LICENSE 还包含随附组件的许可：bsdiff 与 SUSignatureVerifier 为 BSD 2-clause，sais-lite 为 MIT，ed25519 为 zlib。全文随 App 发布在 `Contents/Resources/Sparkle-LICENSE.txt`。
- `Sources/HalcyonApp/Integrations/Updates/Updater.swift` 封装 `SPUStandardUpdaterController`。构建时用 `HALCYON_UPDATE_FEED_URL` 指定固定的 HTTPS appcast 地址，用 `HALCYON_UPDATE_CHANNEL=stable|beta` 指定渠道；不设更新源的本地构建关闭更新，不回退到 GitHub 或其他源。
- 正式版和测试版使用同一个长期有效的 HTTPS 索引。正式版只接收默认频道（无 `sparkle:channel`）；测试版接收默认频道和 `beta`，因此可以升级到构建号更高的正式版。仅测试条目由 `generate_appcast --channel beta` 标记。GitHub 的 `releases/latest` 并不指向预发布，私有 Release 也不是匿名更新源。
- 清晏的共享索引为 [appcast.xml](https://raw.githubusercontent.com/Serein-Zhang/Halcyon-Updates/main/appcast.xml)。公开的 `Serein-Zhang/Halcyon-Updates` 只托管索引、签名更新 ZIP 和校验值；源码及手动安装的 DMG 留在私有仓库。更新 ZIP 的下载前缀指向分发仓库里本次构建的独立 Release，不覆盖旧资产。
- Sparkle 不发送可选的系统概况（机型、CPU、内存等）。更新请求仍会向相应主机及其 CDN 暴露 IP 地址和 User-Agent（如应用及版本信息）；手动检查和启用自动检查是不同的用户选择。
- Sparkle EdDSA 私钥沿用折扇时期的密钥，由 `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account fanfold` 管理；`HALCYON_SPARKLE_ACCOUNT` 默认 `fanfold`。私钥保存在维护者 Mac 登录钥匙串（service `https://sparkle-project.org`，account `fanfold`），公钥内嵌于 `Resources/App/Info.plist` 的 `SUPublicEDKey`。备份可用 `generate_keys --account fanfold -x <文件>` 导出，并在另一台 Mac 用 `-f <文件>` 导入；备份与私钥同等保密，离线保管。丢失私钥后，已安装版本无法验证新更新。
- **旧版迁移：** `beta0.3`（`0.3.0`，构建 `2`）内置的旧地址返回 404，构建 `3` 未配置更新源。两者都需要手动安装签名、公证的 `beta0.3-build4`，才能接收之后构建号更高的 beta 更新。

## 直接分发（Developer ID、公证、Sparkle）

当前维护机已准备 Team ID `5NVURXBRZM` 的 Developer ID Application 身份及 Sparkle account `fanfold`。首次发布前需以 `xcrun notarytool store-credentials halcyon-notary …` 创建公证钥匙串 profile；发布前确认对应私钥可用、Sparkle 公钥与 `Resources/App/Info.plist` 匹配；不要在仓库保存或输出凭据。证书或凭据需重建时才另行办理，不要重复签发。
也可直接使用已有 App Store Connect 团队 API 密钥：以 `HALCYON_NOTARY_KEY_PATH`、`HALCYON_NOTARY_KEY_ID` 和 `HALCYON_NOTARY_ISSUER_ID` 向脚本指定钥匙文件、密钥 ID 和签发者 ID，并且不设置 `HALCYON_NOTARY_PROFILE`。脚本不会创建或更改凭据。

可用 `python3 Scripts/release/asc.py get /v1/certificates` 查询 Apple 证书。客户端依赖 Python 的 PyJWT 和 requests，默认从 `~/Library/Application Support/Halcyon/apple-signing/` 读取 API 凭据，也可通过 `HALCYON_ASC_DIR` 指定目录；不要提交或公开凭据。签发、撤销证书及发布仍须分别取得单独授权。

每次发布：

1. 更新应用、小组件的版本号和[变更记录](../../CHANGELOG.md)。为所有频道分配递增且唯一的构建号；正式版使用 `vX.Y.Z` 标签。旧标签不移动，已下载的包不覆盖。
2. 运行：

   ```sh
   HALCYON_DEVELOPER_ID="Developer ID Application: SHUO ZHANG (5NVURXBRZM)" \
   HALCYON_NOTARY_PROFILE=halcyon-notary \
   HALCYON_UPDATE_FEED_URL='<固定 HTTPS appcast 地址>' \
   HALCYON_UPDATE_DOWNLOAD_URL_PREFIX='<更新 ZIP 的 HTTPS 下载前缀>' \
   HALCYON_UPDATE_APPCAST_SEED='/path/to/previous/appcast.xml' \
   HALCYON_UPDATE_CHANNEL=stable \
   sh Scripts/release/make-release.sh
   ```

   `HALCYON_UPDATE_APPCAST_SEED` 指向上次发布的可信索引副本；首次建索引时用 `HALCYON_UPDATE_INITIALIZE_APPCAST=1` 代替，两者不能同时设置。发布 beta 时只改频道和本次 ZIP 的下载前缀，不换索引地址。以上路径和 URL 是占位说明，不是现成的更新服务器。

   脚本检查发布前置条件，包括 Developer ID、公证凭据和 Sparkle 私钥对应的公钥（须与 `SUPublicEDKey` 一致）。更新 ZIP 来自已签名、公证并 staple 的 App；`generate_appcast` 把 ZIP 的 EdDSA 签名写入索引的 `sparkle:edSignature`。保留匹配的 dSYM 供符号化崩溃报告，不上传。
3. 发布须单独授权。先上传新 ZIP，验证能从索引中的 URL 下载，再部署保留其他频道条目的新索引。只在下列放行项通过后宣布可用。

### 手动分发的测试版

- 没有可匿名访问的可信更新源时，不要填占位地址。清除 `HALCYON_UPDATE_*` 构建变量，以 `HALCYON_ARCHS="arm64 x86_64"` 和 `HALCYON_SIGN_IDENTITY` 指定的 Developer ID 执行 `sh Scripts/build/build-app.sh release`。
- 公证 App 的 ZIP 并给 `.app` 装订票据，再用 `sh Scripts/release/build-dmg.sh <Halcyon.app> <输出.dmg> <卷名>` 组装只读安装映像。DMG 单独用同一 Developer ID 签名、公证、装订并经 Gatekeeper 验证；`sh Scripts/release/dmg-check.sh <输出.dmg>` 核对映像内容和 Finder 布局元数据。实机打开时确认背景、两个图标和拖放指引完整可见。
- 将通过检查的 DMG 和 SHA-256 校验文件附到独立 GitHub 预发布。先推送指向发行源码的新标签，再使用 `gh release create --verify-tag --prerelease --latest=false`；不上传 dSYM、公证用 ZIP 或 appcast。

### 自动更新放行项

- **渠道与版本：** 核对成品配置与目标渠道一致。隔离验证 stable 客户端可从较低构建号升级到正式更新，在索引只有 beta 条目时不提示更新；beta 客户端可升级到同渠道的更高构建号。无源构建不启动 Sparkle、不发更新请求，用户可从更新设置手动打开 GitHub 发布页。
- **制品与签名：** 有效 ZIP 必须能以目标客户端内嵌公钥通过校验；公钥缺失或无效不得启用更新。签名缺失、签名错误（含使用错误密钥）或 ZIP 内容被改动时必须拒绝安装。Developer ID 签名、公证和 staple 另行验证，不能替代 EdDSA。
- **匿名可达：** 部署后从无登录、无令牌的环境 GET 共享索引及其引用的更新 ZIP，确认重定向全程为 HTTPS，得到实际 XML 和与签名匹配的 ZIP，而非登录页或 404。仅本地验证通过不代表已部署。
- **偏好与隐私：** 验证已有自动检查偏好在升级后保留、关闭后不再定时检查、手动检查不改变自动检查偏好，不强制启用自动下载或退出应用。请求不携带系统概况。

## 本地签名

本地自签名身份可使同一证书签名的重建保持稳定的代码身份，通常不必在每次重建后重新安装助手。脚本优先使用 `HALCYON_SIGN_IDENTITY`；未设置时先查找可用 Developer ID Application 身份，设置 `HALCYON_LOCAL_SIGNING=1` 可跳过此步。随后若专用钥匙串和密码文件均存在，就解锁钥匙串并查找名为 `Halcyon Local Signing` 的身份（密码不对时报错退出，不会悄悄改用 ad-hoc）；缺少其中任一文件，或钥匙串中没有该身份时，回退到 ad-hoc。换证书或切换签名身份后，需在设置中更新／重新安装助手并输入一次管理员密码。即使身份相同，协议版本变化仍可能要求更新助手。本地签名没有 Team ID，因此关闭库验证，见 [签名与 Hardened Runtime](#签名与-hardened-runtime)。 本机未配置此可选身份，默认使用 Developer ID。

**先阅读[安全风险](../../SECURITY.md#本地签名身份的风险)。** 下列步骤创建新的自签名证书和私钥，须事先取得证书签发的单独授权；不要在已有同名钥匙串或密码文件时覆盖它们。私钥、密码和导出的 PKCS#12 不得放入仓库或分享；本地密码文件使当前用户的程序可能使用该签名身份。

在 macOS 终端执行以下示例（需要 OpenSSL 和 Python 3）。它创建带 codeSigning 扩展用途的自签名证书，将身份导入专用钥匙串，保留现有搜索列表并授予 `codesign` 访问权限；临时密钥材料在命令结束时删除。

```sh
(
  set -eu
  umask 077
  KEYCHAIN="$HOME/Library/Keychains/halcyon-dev-signing.keychain-db"
  DIR="$HOME/Library/Application Support/Halcyon/dev-signing"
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
CN = Halcyon Local Signing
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

如系统不信任自签证书导致签名失败，需由用户在钥匙串访问中检查该证书并决定是否将其用于代码签名；不要绕过系统授权或安全提示。可用 `security find-identity -v -p codesigning "$HOME/Library/Keychains/halcyon-dev-signing.keychain-db"` 检查有效身份。脚本在本地签名时会读取密码文件解锁钥匙串；运行环境和当前用户账户必须可信。

不再需要时，先退出使用该身份的应用；在终端移除专用钥匙串、从用户搜索列表中去掉其路径，再删除不再使用的密码文件。删除钥匙串会销毁其中的私钥，无法再使用该身份签名：

```sh
KEYCHAIN="$HOME/Library/Keychains/halcyon-dev-signing.keychain-db"
python3 - "$KEYCHAIN" <<'PY'
import shlex, subprocess, sys
current = shlex.split(subprocess.check_output(
    ["security", "list-keychains", "-d", "user"], text=True))
remaining = [p for p in current if p != sys.argv[1]]
subprocess.run(["security", "list-keychains", "-d", "user", "-s", *remaining], check=True)
PY
security delete-keychain "$KEYCHAIN"
rm -f "$HOME/Library/Application Support/Halcyon/dev-signing/keychain-password"
```

移除身份不会自动卸载已安装的助手；若不再需要助手，请使用应用设置中的卸载入口，或按[README](../../README.md)手动卸载。后续以其他身份构建并使用控制功能时需重新安装助手。
