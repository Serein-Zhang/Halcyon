# 听岚 · Mistwhisper

中文产品名「听岚」，英文产品名 **Mistwhisper**。`SereinFan` 是仓库、Swift package 和可执行文件的工程名。

独立的 macOS 风扇监控项目。当前可运行入口是只读诊断程序，通过 Foundation 读取系统热压力；尚不提供温度、风扇 RPM 或控制功能。无需管理员权限或开发者证书。

## 开发

需要 macOS 13 或更新版本和 Swift 6.0 或更新版本。仓库根目录运行：

```sh
swift run SereinFan
```

也可用 Xcode 打开 `Package.swift`。在仓库根目录运行 `omp` 进入该项目。首个开发里程碑是只读风扇遥测；菜单栏界面和特权写入不属于当前构建。
