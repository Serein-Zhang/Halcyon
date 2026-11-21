# 听岚 · Mistwhisper

工程标识为 SereinFan。此仓库独立于 REA_FULL_ACCESS。当前只有基于 Foundation 的只读 macOS 诊断程序，不包含 GUI、SMC 写入或后台服务。

- `Package.swift` 声明平台和 targets；在 Xcode 中直接打开此文件。
- `Sources/SereinFan/main.swift` 是诊断入口。最小验证：在仓库根目录运行 `swift run SereinFan`，按实际机器状态报告热压力，不固定期望它为 nominal。
- 下一里程碑是只读风扇遥测。增加硬件读取时区分无风扇、不可用和实际零转速，不为未知机型猜测读数。
- 项目硬性边界见同目录 `RULES.md`。不需要下载额外工具或申请签名身份即可本地开发当前版本。
