# 开发与贡献

项目需要 macOS 13 或更高版本与 Swift 6 工具链；可用 Xcode 打开 `Package.swift`。先阅读 [工程边界](docs/development/ENGINEERING-RULES.md) 和 [架构说明](docs/architecture/ARCHITECTURE.md)。本项目以 MIT 许可证发布，完整条款见 [LICENSE](LICENSE)。提交贡献即表示你有权贡献相关内容，并同意该贡献按本项目 MIT 许可证授权。

## 本地验证

```sh
make build
make test
make check
make app
sh -n Scripts/build/build-app.sh
sh Scripts/build/build-app.sh release
plutil -lint .build/Halcyon.app/Contents/Info.plist
codesign --verify --deep --strict .build/Halcyon.app
```

`sh Scripts/build/build-app.sh debug` 可构建调试包 `.build/Halcyon.app`，会覆盖该路径下的 bundle；默认优先使用可用的 Developer ID Application 身份，其余签名选择见[发布说明](docs/release/RELEASING.md)。需要强制 ad-hoc 时可设置 `HALCYON_SIGN_IDENTITY=-`。`swift run Halcyon --diagnostics` 和 `swift run Halcyon --smc-diagnostics` 是只读诊断，会读取本机硬件。应用可执行文件改名后，已安装的后台助手会在设置中显示「需要更新」，需由用户在现场授权更新一次，不得由脚本或自动化流程触发。需要检查菜单栏时运行 `open .build/Halcyon.app`。不要把真实机器的诊断输出、凭证或签名私钥提交到仓库。

CI 运行 Swift 测试、release 打包、plist 和签名校验，不启动 GUI、不申请管理员授权，也不写真实 SMC。单元测试通过不等于 GUI 或硬件控制通过。变更时针对受影响的解码、状态、事务和错误处理增加有意义的测试；报告实际运行的检查及未覆盖的行为。需要真实硬件写入、签发证书或发布时，遵循[工程边界](docs/development/ENGINEERING-RULES.md)的单独授权要求。

提交或 pull request 应说明问题、行为变化、验证方法和剩余风险。不要把未经验证的机型、读数或控制能力写成已支持；更新硬件相关逻辑时记录机型、系统版本、证据和恢复结果，移除敏感信息。引入第三方代码前记录固定版本、来源与许可证。

## 文件归属与分支

文件按功能域目录归属；完整 target 职责和路径结构以 [仓库结构与工程约定](docs/architecture/REPOSITORY.md) 为准。分配改动时优先选择对应功能域目录，测试镜像源码目录：

| 功能域 | 应用页面 | Core 逻辑 | 平台实现 |
|---|---|---|---|
| 总览 | `Sources/HalcyonApp/Features/Overview/` | `Sources/HalcyonCore/Overview/` | — |
| 性能 | `Sources/HalcyonApp/Features/Performance/` | — | `Sources/HalcyonPlatform/Metrics/` |
| 电源 | `Sources/HalcyonApp/Features/Power/` | — | `Sources/HalcyonPlatform/Power/` |
| 传感器 | `Sources/HalcyonApp/Features/Sensors/` | `Sources/HalcyonCore/Sensors/` | `Sources/HalcyonPlatform/Sensors/` |
| 风扇控制 | `Sources/HalcyonApp/Features/FanControl/` | `Sources/HalcyonCore/FanControl/` | `Sources/HalcyonPlatform/FanControl/`、`Sources/HalcyonPlatform/Helper/`、`Sources/HalcyonHelper/` |
| 菜单栏、设置与引导 | `Sources/HalcyonApp/Features/{MenuBar,Settings,Onboarding}/` | `Sources/HalcyonCore/MenuBar/` | — |
| 拂尘与日常工具 | `Sources/HalcyonApp/Features/{Sweep,DailyTools}/` | `Sources/HalcyonCore/Sweep/` | `Sources/HalcyonPlatform/Sweep/` |

共享设计系统归 `Sources/HalcyonUI/`，应用集成归 `Sources/HalcyonApp/Integrations/`；测试放在对应的 `Tests/<Target>Tests/` 并镜像源码功能域。跨域共享文件、`Package.swift`、资源和脚本由相关改动共同评审，不以历史模块分支划定所有权。

`main` 是唯一主干，始终保持可构建且自动化测试通过。`ui/library` 是设计系统的长期分支，定期与 `main` 双向同步。其他工作从最新 `main` 建立短期 `<类型>/<模块>-<主题>` 分支，类型使用 `feat`、`fix`、`refactor`、`docs`、`chore`、`test` 或 `perf`；经 PR 合入 `main` 后删除。不再使用 `module/*` 长期分支。提交信息采用 Conventional Commits 前缀加中文摘要，例如 `refactor: 按功能域整理 HalcyonApp 目录`。详见 [REPOSITORY.md 第 8 节](docs/architecture/REPOSITORY.md#8-分支提交与版本)。

所有分支都通过 pull request 合并，等待 CI 检查通过。提交或 pull request 应说明问题、行为变化、验证方法和剩余风险；发布前更新变更记录。CI 也会在直接推送 `main` 后运行；仓库设置是否强制检查取决于 GitHub 账户提供的保护能力。安全相关行为仍按[工程边界](docs/development/ENGINEERING-RULES.md)的单独授权要求处理。
