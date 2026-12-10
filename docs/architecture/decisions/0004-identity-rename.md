# ADR 0004：target 与可执行文件改名

## 状态

已接受，2026-11-29。

## 背景

Swift Package 的历史 target 名和应用可执行文件名仍带有旧产品名称，不再符合「清晏 · Halcyon」的工程命名。用户机器上已有设置、钥匙串、快捷指令和后台助手，不能随源码名称一起变更。

## 决定

2026-11-29 将 `SereinFan`、`SereinFanHelper`、`MistCore`、`FanfoldWidget` 分别改为 `HalcyonApp`、`HalcyonHelper`、`HalcyonPlatform`、`HalcyonWidget`；`SereinFanTests` 与 `MistCoreTests` 改为 `HalcyonAppTests` 与 `HalcyonPlatformTests`，许可证编解码测试移入新建的 `LicenseCoreTests` target。应用和助手可执行文件分别改为 `Halcyon` 与 `HalcyonHelper`。保持 bundle ID、XPC 服务与协议签名、钥匙串服务、app group、已持久化设置键、许可证前缀及 App Intent 类型名不变。已安装的 Halcyon 助手需由用户在现场授权重装一次；Agent 不触发该安装。旧版折扇助手按工程规则保留，不由本次改名处理。

## 后果

源码和构建产物使用新名称，同时继续识别已有的稳定标识。助手重装需用户现场完成管理员授权；不可变标识清单见[仓库结构规范](../REPOSITORY.md#5-不可变标识)。

## 后续说明

2026-12：收费机制已移除，所有功能免费开放，项目以 MIT 许可证开源。