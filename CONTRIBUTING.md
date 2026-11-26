# 开发与贡献

项目需要 macOS 13 或更高版本与 Swift 6 工具链；可用 Xcode 打开 `Package.swift`。先阅读 [工程边界](.omp/RULES.md) 和 [架构说明](docs/ARCHITECTURE.md)。仓库当前没有授予第三方使用或再分发权限的许可证；有意贡献或复用时请先与仓库所有者确认。

## 本地验证

```sh
swift test
sh -n Scripts/build-app.sh
sh Scripts/build-app.sh release
plutil -lint .build/Fanfold.app/Contents/Info.plist
codesign --verify --deep --strict .build/Fanfold.app
```

`sh Scripts/build-app.sh debug` 可构建调试版官网包 `.build/Fanfold.app`，会覆盖该路径下的 bundle；默认优先使用可用的 Developer ID Application 身份，其余签名选择及商店版构建见[发布说明](docs/RELEASING.md)。需要强制 ad-hoc 时可设置 `FANFOLD_SIGN_IDENTITY=-`。`swift run SereinFan --diagnostics` 和 `swift run SereinFan --smc-diagnostics` 是只读诊断，会读取本机硬件。需要检查菜单栏时运行 `open .build/Fanfold.app`。不要把真实机器的诊断输出、凭证或签名私钥提交到仓库。

CI 运行 Swift 测试、release 打包、plist 和签名校验，不启动 GUI、不申请管理员授权，也不写真实 SMC。单元测试通过不等于 GUI 或硬件控制通过。变更时针对受影响的解码、状态、事务和错误处理增加有意义的测试；报告实际运行的检查及未覆盖的行为。需要真实硬件写入、签发证书或发布时，遵循 `.omp/RULES.md` 的单独授权要求。

提交或 pull request 应说明问题、行为变化、验证方法和剩余风险。不要把未经验证的机型、读数或控制能力写成已支持；更新硬件相关逻辑时记录机型、系统版本、证据和恢复结果，移除敏感信息。引入第三方代码前记录固定版本、来源与许可证。

## 分支与集成

`main` 保存已通过自动化检查的集成版本。日常工作从最新 `main` 创建 `feat/…`、`fix/…` 或 `docs/…` 分支，通过 pull request 描述和审查变更；等待 `Swift 6 tests and app bundle` 检查通过后合并。提交信息用简短前缀说明目的，例如 `fix: preserve unavailable sensor readings`。合并后删除已完成分支，发布前更新变更记录。CI 也会在直接推送 `main` 后运行；仓库设置是否强制检查取决于 GitHub 账户提供的保护能力。

发布准备和本地包的限制见 [发布流程](docs/RELEASING.md)。安全问题按 [SECURITY.md](SECURITY.md) 私下报告。
