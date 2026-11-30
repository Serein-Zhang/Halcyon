# ADR 0002：直接分发，不上架 Mac App Store

## 状态

已接受，2026-11-29。

## 背景

产品需要通过后台特权助手提供风扇控制，并以 Sparkle 分发应用更新；当前发布方案使用 Apple Developer ID 与公证。

## 决定

不上架 Mac App Store。通过官网与 GitHub 直接分发，发行构建使用 Developer ID 签名、Hardened Runtime 和 Apple 公证，并由 Sparkle 提供更新。

## 后果

发布流程由维护者负责签名、公证、更新 feed 与发行物；应用不按 Mac App Store 沙盒或审核流程交付。凭据、签名材料与发布授权按[发布说明](../../release/RELEASING.md)和工程边界管理。