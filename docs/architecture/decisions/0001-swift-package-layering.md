# ADR 0001：Swift Package 分层与依赖方向

## 状态

已接受，2026-11-29。

## 背景

应用同时包含硬件与系统访问、无界面业务规则、共享界面、应用外壳及特权风扇控制。明确边界可避免业务逻辑依赖 UI，也避免普通模块取得硬件写入路径。

## 决定

按 Swift Package targets 分层：`CSMC` → `HalcyonPlatform` → `HalcyonCore` → `HalcyonUI` → `HalcyonApp`。`HalcyonHelper` 仅依赖 `HalcyonPlatform`；`Brand` 与 `LicenseCore` 保持独立，分别供界面／工具和许可证逻辑使用。依赖不得逆向或成环；`HalcyonCore` 不依赖 `SwiftUI`、`AppKit`，平台层不依赖 Core。详细目录和允许依赖以[仓库结构规范](../REPOSITORY.md)为准。

## 后果

功能实现按所属层放置，跨 target 的接口保持显式；新增 target 仅在出现第二个使用方或需要独立信任边界时考虑。

## 后续说明

2026-12：收费机制已移除，所有功能免费开放，项目以 MIT 许可证开源。