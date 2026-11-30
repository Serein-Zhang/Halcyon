# 交接给核心分支：清晏自身 CPU 超出预算

来源：`ui/library` 分支 UI 重构（2026-11-28）实机验收。按用户裁决，UI 分支不处理，由核心分支调查与修复。UI 分支未对 CPU 做任何代码改动。

## 现象

`docs/product/PRODUCT.md` 预算：主窗口 < 2%，仅菜单栏 < 0.5%。重构后版本（`.build/Halcyon.app`，Mac17,9，macOS 27.3，采样间隔默认 2 秒）实测：

| 状态 | 有效读数（%，去首值） | 均值 | 峰值 |
|---|---|---:|---:|
| 概览 | 16.4, 54.0, 21.0, 44.6, 11.9, 61.2, 15.2 | 32.0 | 61.2 |
| 散热 | 52.6, 21.1, 78.0, 58.6, 25.8, 92.9, 12.6 | 48.8 | 92.9 |
| 性能 | 3.5, 54.4, 3.5, 58.1, 13.0, 45.1, 17.8 | 27.9 | 58.1 |
| 主窗口关闭（仅菜单栏） | 14.2, 38.4, 15.1, 40.8, 12.9, 51.3, 2.7 | 25.1 | 51.3 |

方法：导航后停止所有 AX/截图调用，`/usr/bin/top -pid <pid> -l 8 -s 1 -stats pid,cpu`，单核百分比。干扰：测量时系统整体负载高（Load Avg ≈ 18.6，用户 25% + 系统 62%），不是隔离基线。对照：重构前版本曾在不同负载下测得传感器页约 4.1%、性能页约 3.1%，因此不能排除重构引入回归，修复前应在同等条件下 A/B 重构前提交 `9dfb913` 与当前 HEAD。

## 热点（`/usr/bin/sample <pid> 5`，主线程样本占比，父子栈不可相加）

- 概览：`CA::Transaction::flush` 14.7%；其中 `CGDrawingLayer.draw → RBInterpolatedDisplayListContents renderInContext` 5.7%，`RB::DisplayList::render → Glyphs::render → draw_glyphs` 约 2.8%；`NSHostingView.layout → ViewGraphRootValueUpdater.render` 3.3%；主线程空等 69%。
- 主窗口关闭后仍有 `CA::Transaction::flush` 22.6%、`CGDrawingLayer.draw` 12.5%——关窗后渲染没有停止。关闭组还出现 `LocalizedTextStorage.resolve → Bundle.localizedString`，未量化。
- 采样任务：HardwareMonitor 大多处于 IOKit HID 同步等待，没有证据表明 SMC 读取占用主线程。

## 已排除／疑似

- 已排除：概览图只有约 30 个点，非“大量历史点”；`AmbientGlow` 无持续动画（无 TimelineView/repeatForever）。
- 疑似（未证实）：隐藏的 `NSHostingController` 根视图（主窗口、popover）仍订阅 `AppModel`/`PanelState`，每次采样整树刷新；`SurfaceActivity` 只冻结图表快照，不阻止隐藏 body 重算。
- 疑似：`numericText` 过渡、仪表与图表端点动画驱动 RenderBox 字形位图重绘与整树布局；本地化／格式化在 body 中反复调用放大成本。
- 菜单栏状态项（`StatusItemsRenderer`）每次采样重绘的成本未单独测。

## 建议与验收

1. 先确认关窗、关 popover 后是哪一棵 NSHostingView 仍在提交 CA transaction，收紧根视图订阅边界与可见性门控。
2. 对数字过渡、图表快照更新、页面隔离做最小 A/B；不得靠降低采样频率掩盖。
3. 修后正常退出、重建、重启，等待 30 秒，各页与关窗按上述 top 方法测量（测量期间禁止 AX 调用），附修后 sample。达标：主窗口各页 < 2%、仅菜单栏 < 0.5%。

## 原始证据

`artifacts/tmp/cpu-handoff/`（top 输出与 sample 全文，已随本分支入库）。实机界面验收截图：`artifacts/tmp/live-verify/`。
