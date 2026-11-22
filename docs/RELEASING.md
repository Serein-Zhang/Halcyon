# 构建与发布

仓库目前提供本地构建流程，不等于已有公开分发流程。发布、签发证书和硬件写入各需遵守 [工程边界](../.omp/RULES.md) 的单独授权要求。不要把凭证或签名私钥放进仓库。

1. 检查工作区、版本信息（`Resources/Info.plist`）和 [变更记录](../CHANGELOG.md)，明确本次版本和验证范围。
2. 在 macOS 上运行 `swift test`、`sh -n Scripts/build-app.sh` 和 `sh Scripts/build-app.sh release`。
3. 对 `.build/Mistwhisper.app` 运行 `plutil -lint .build/Mistwhisper.app/Contents/Info.plist` 和 `codesign --verify --deep --strict .build/Mistwhisper.app`。脚本使用 ad-hoc 签名，仅用于本地完整性；这不是 Developer ID 签名、Apple 公证或可分发性证明。
4. 将自动化结果与实际 GUI、硬件、授权和恢复验证分别记录。没有完成的检查应明确标为未验证；不能根据模拟测试声称风扇控制成功。
5. 只有在取得所需发布授权、确定分发方式和签名身份后，才执行签名、公证和发布；按实际分发方式另行验证安装和启动。

CI 的配置见 [工作流](../.github/workflows/ci.yml)，它不启动 GUI、不调用授权流程或写硬件。Info.plist 中的版本字段本身不证明该版本已经发布。
