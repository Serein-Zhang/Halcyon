# 界面交接

## 当前状态

- UI_MOTION_PLAN v2 已完成代码集成：模块入口与不可用后端契约、Core Animation 连续播放、材质相对悬停与 PointerGlow、中性滑块与设置分类、电池能量色及独立充电/严重度。
- 已通过针对性检查、签名调试构建与下述静态/实机验收；未测项目单列，不以实现或静态截图冒充现场通过。
- 空间透镜与日常工具的默认后端仍未接入：扫描与工具开关明确禁用。结果树、启用/关闭/失败截图使用测试夹具，不代表真实磁盘扫描或系统设置更改。
- 900×600 下品牌和页脚固定，导航列表可滚动；初次布局后将当前页面滚入可见区域。

## 检查证据

- `swift test --filter 'Chart|YAxis|Sparkline|DesignFoundation|FixFoundation|SelectionControls|selectionAX|AppModelTests|ModuleServicesTests|Overview|BatteryPresentation|FixPerfPower|AppModulesTests|ButtonStylesTests'`：输出汇总 37 + 60 + 3，通过；画廊与原生窗口两项按需测试默认跳过。日志 `/tmp/halcyon-ui-v2-tests.log`。
- `HALCYON_CHART_WINDOW_TESTS=1 swift test --filter nativeWindowRendererStopsWhenInactiveAndReducedMotionNeverSubmits`：1 项通过。真实 NSWindow 中确认播放动画存在，停用、隐藏与注入 Reduce Motion 后动画键为空；没有更改系统动态效果偏好。日志 `/tmp/halcyon-ui-v2-native-chart.log`。
- 后续工具夹具修改后 `swift test --filter ModuleServicesTests`：14 项通过。日志 `/tmp/halcyon-ui-v2-modules-check.log`。
- 最后侧栏修改后，定向 `UISnapshotRenderer.renderPages` 通过（11.765 秒），900×600 当前行、品牌与完整页脚经截图复核通过；`sh Scripts/build-app.sh debug` 签名打包通过，无管理员提示、无新增编译警告。日志 `/tmp/halcyon-ui-v2-modules-render.log`、`/tmp/halcyon-ui-v2-build-final.log`。
- 本地化检查通过：909 个应用键、844 个来源键，缺失与未本地化均为 0。

## 视觉与实机证据

证据目录：`.build/ui-v2-20261129/`。

- 模块：`window-{spaceLens,dailyTools}-{light,dark}-narrow.png`，900×600 品牌、当前选中行、设置、帮助、系统自动说明与退出均完整，无重叠，未选图标为中性色。`spaceLens-ready-*.png` 展示受保护与未知大小；`dailyTools-active-*-narrow.png` 同时展示启用至到期、关闭和真实错误回读。
- 电池：`battery-{full-100,low-8,charging-50,low-charging-8,missing,invalid-level-watts}-{dashboard,power}-{light,dark}.png`。金色曲线、完整 100% 水平线、低电量与充电并列、缺测/瓦数回退经静态复核通过。
- 设置、面板与控件：`settings-*.png`、`panel-*.png`、`selection-controls-*.png`；含浅深与英文长标签。真实模块胶囊见 `live-settings-modules.png`。
- 实机模块入口、⌘6/⌘7、视图菜单编号、设置开关与侧栏/菜单同步已验证，并恢复测试时更改的模块偏好；未触发真实扫描或工具更改。
- 实机 AX：`live-fan-radiogroup.ax.txt` 为单名称 `radiogroup "风扇模式"`，子项为 radio，系统自动为 true。只读观察，未点击任何风扇模式。趋势指标原生 AXPress、← 切回、快速反向切换与最终绑定回读通过；设置分类 AXPress 通过。
- 实机连续图表：`motion/frames.json`、`motion/measurement.json` 与 30 张原始帧。实际采集间隔约 157 ms，总跨度 4.576 秒；历史黄色轨迹位移 0→−82 px，线性拟合 R²=0.99907，无回跳。不是 100 ms 精度采集，也不能据此宣称显示帧率。后续修改未改变图表实现。
- `sample.txt` 为真实应用 5 秒主线程采样，未出现本次新增的显示链接/逐帧回调符号；不据此宣称整体 CPU 已达预算。
- `live-overview-final.png` 与同名 `.ax.txt` 为最终构建真实主窗口。无人值守期间已实测后台 AX 与定向键盘可用，无需密码或新授权。

## 明确未测

- 新悬停淡入淡出、PointerGlow 跟手、系列切换的现场淡化品质、真实光标扫描浮窗、风扇图标旋转品质；用户此前确认的既有悬停与竖线仍是有效证据，不冒充本轮新增效果验收。
- 菜单栏 popover 的现场角色、可见性停播和读数按钮悬停：当前可观测菜单栏中未找到清晏入口，未展开系统隐藏项、切换 Space 或猜坐标。
- 设置分类的一次后台焦点请求被宿主以无法确认用户 key window 拒绝；没有切换前台或请求新批准。分类原生点击与共享桥方向键分别有实机证据，不合并宣称该次分类方向键通过。
- 系统 Reduce Motion 全局偏好下的整应用效果、900 pt 实机窗口尺寸、120 Hz / ProMotion、跨屏切换、小组件实际宿主与华氏度画面；静态图不证明这些项目。

## 范围之外

- 性能页进程列表与真实模块后端仍按核心分支契约推进，见 `../MODULE_BACKEND_HANDOFF.md`。
- 自身 CPU 超预算继续由核心分支处理，见 `../CPU_HANDOFF.md`；本轮未重跑既有慢场景，也未宣称修复。
- 未安装、卸载或连接旧折扇助手，未触发 sudo、管理员授权或风扇写入。

## 窗口框架协调

- 已实现：紧凑透明的原生标题栏与两栏背景连续；保留系统窗口控件与侧栏切换。页面标题、说明和正文共用边界，页面操作宽度不足时下移；散热搜索与导出不再占用系统工具栏。
- 侧栏改用显式紧凑分组和独立滚动；900×600 浅深截图中七个主入口、设置、帮助与退出完整可见，导航与底部按钮统一水平边距。
- 原生窗口截图入口：`HALCYON_UI_SNAPSHOT_NATIVE_WINDOW=1`。此模式复用主窗口配置并捕获主题框；默认离屏视图截图不变。
- 代码最后修改后，定向 `UISnapshotRenderer` 通过（散热浅深、宽窄）；公共布局修改后还检查了概览、性能和设置。最后本地化检查为 910 个应用键、845 个来源键，缺失与未本地化均为 0。日志：`/tmp/halcyon-ui-shell-sensors-final.log`、`/tmp/halcyon-ui-shell-render.log`、`/tmp/halcyon-ui-shell-l10n.log`。
- `sh Scripts/build-app.sh debug` 签名打包通过，产物 `.build/Halcyon.app`。其后仅调整、验证截图工具并删除临时预览保持逻辑，没有再次修改应用代码或资源。
- 证据目录：`.build/ui-shell-20261129/`。浅色侧栏切换图标在主题框离屏截图中近乎空白；独立真实 NSWindow 的合成器截图 `live-fixture-sensors-light.png` 中图标可见、两栏与标题栏连续。不能由此断定离屏异常的具体成因，也不将其当作点击测试。
- 当前用户应用未退出或替换：宿主无法确认后台焦点恢复目标，并曾报告用户正在输入；未主动接管。实际切页、搜索输入、侧栏折叠和动态窗口缩放未在新版应用中验证。独立夹具窗口已关闭，临时预览代码已删除；未触发硬件写入或助手安装。
