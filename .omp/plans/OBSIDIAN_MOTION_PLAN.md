# 诊断 Obsidian 与 macOS 的动画减少

## 背景与已测证据

用户要求检查 Obsidian 及多款应用在界面切换时的淡入/淡出减少或消失，重点确认是否开启了 macOS 的无障碍减弱效果。目标是确认系统开关与应用实际感知状态，并用 Obsidian 的具体界面切换验证；桌面切换不是用户最后确认的主要症状。只做诊断，不更改无障碍设置、主题、插件或显示器配置。

- macOS 27.3（26C5047e）：`NSWorkspace` 的 `accessibilityDisplayShouldReduceMotion`、`accessibilityDisplayShouldReduceTransparency`、`accessibilityDisplayShouldIncreaseContrast` 和 `NSProcessInfo.isLowPowerModeEnabled` 均读到 `false`。没有发现 `com.apple.dock` 的 `expose-animation-duration` 或全局 `NSAutomaticWindowAnimationsEnabled` 显式覆盖。
- Obsidian 1.15.1 在前台运行。CoreGraphics 的显示器边界和窗口边界吻合：当前窗口在 PA32UCG（60 Hz），另有 ASUS PA328CGV（165 Hz）与内建屏（当时报告 120 Hz）。60 Hz 能解释帧间隔差异，不能证明淡入/淡出被禁用。`NSScreen.screensHaveSeparateSpaces` 报告 `false`；这描述 Spaces 布局，不是动画开关。
- 当前打开的资料库标准配置 `.obsidian/appearance.json` 未发现自定义主题和启用 CSS 片段；没有发现主进程显式强制减少动态效果或禁用 GPU 的启动参数。社区插件实际加载状态和 Obsidian 渲染进程实际感知的 `prefers-reduced-motion` 未确认。

- 已直接读取本机 `~/Library/Application Support/obsidian/obsidian-1.15.1.asar` 内的 `app.css`，未解包或执行代码：唯一的 `@media(prefers-reduced-motion:reduce)` 规则禁用的是视图标题栏的加载图标动画，并不覆盖整个应用。默认样式仍声明 `.clickable-icon svg` 的透明度过渡、`.lightbox-titlebar` 的 `opacity .15s` 等；这证明样式存在，不证明当前运行时触发了它。未发现桌面端普通 `.modal` / `.prompt` 选择器显式声明淡入淡出；不将 CSS 静态缺省解释为历史版本回归。

- 用户再次要求继续后，重新读取系统当前生效状态；上述四个布尔值仍全部为 `false`。因此尚无“系统已开启减弱动态效果”的证据，仍需 UI 与 Obsidian renderer 两端交叉确认。

## 执行步骤

0. 先读取适用的 `macos-shared-desktop-coordination` 与 `computer-use` 技能并依照宿主规则取得共同桌面写锁；唯一写者串行执行所有导航，用户接管前台立即停止依赖前台的动作。此次宿主要求用 eval 的原生 `computer` 处理桌面，不用 Bash 或 AppleScript 代替 UI。先读取系统设置进程基线；若未运行，用 `computer.apps.open("com.apple.systempreferences")` 返回的窗口继续，若已运行则复用现有窗口。通过实际 AX 控件导航到「无障碍／辅助功能 → 动态效果」，记录「减弱动态效果」当前开关值与新鲜截图，再到「显示」记录「降低透明度／增强对比度」。设置名称以现场 UI 为准；若找不到控件，用系统设置自带搜索定位，不猜坐标。只导航不点击开关；出现权限提示不授予。界面与系统 API 一致为关闭时，明确排除“当前打开了这些系统开关”这一解释，但不排除应用缓存或自身样式。若 UI 与 API 不一致，两者并列报告，绝不通过反复开关“修复”。无法读取 UI 则保留已测 API 值和 UI 未确认事实，继续 Obsidian 检查。
1. 保持 Obsidian 1.15.1、现用资料库、主题、插件、系统设置和显示器配置不变。按 `md.obsidian` 重新定位 Obsidian 的可访问窗口，不复用旧窗口 ID。先用当前显示器测试已知锚点：将指针移入/移出有 SVG 的工具栏图标，分别观察渐变与是否有任何变化；然后打开、退出一次 Obsidian「设置」对话框，不点击选项。只切换瞬态界面，不打开或修改笔记。若工具栏图标没有可见的前后透明度差异，该次 hover 不计为动画缺失。
2. 若要区分实时媒体查询和最终 CSS，获准观察界面后用 Obsidian 的「View／显示」菜单中实际存在的开发者工具命令打开 DevTools；不启动新实例、不添加远程调试参数、不使用媒体模拟。若菜单没有入口或权限不足，跳过，保留渲染器读值未知。在 Console 中运行下面的只读表达式。`reduceMotion: true` 与系统已读到的 `false` 并存只证明渲染器与系统报告不一致，不证明所有淡入淡出由此禁用。`icons` 列出计算后的 CSS，不把有 duration 但没有实际样式变化的控件当作有动画。

   ```js
   ({
     reduceMotion: matchMedia("(prefers-reduced-motion: reduce)").matches,
     icons: Array.from(document.querySelectorAll(".clickable-icon svg"))
       .filter(el => el.getBoundingClientRect().width > 0)
       .slice(0, 8)
       .map(el => {
         const style = getComputedStyle(el);
         return { opacity: style.opacity, property: style.transitionProperty, duration: style.transitionDuration };
       }),
     dialogs: Array.from(document.querySelectorAll(".modal, .prompt")).map(el => {
       const style = getComputedStyle(el);
       return { property: style.transitionProperty, duration: style.transitionDuration, animation: style.animationName };
     })
   })
   ```

3. 在 DevTools 的 **Animations** 面板以正常速度观察一次同样的交互，记录有无 opacity 轨道和时长；如果面板不可用，只记录实际可见现象，不用单张截图断言动画不存在。如果面板记录到其他属性、不包含 opacity，只报告这一次对话框或图标交互；不外推到所有 Obsidian UI。完成后仅关闭本轮打开且仍可确认归属本轮的 DevTools 和设置对话框。
4. 用户主要症状是应用内部切换，不主动切换桌面、不移动 Obsidian 窗口，不创建桌面，也不退出全屏。60 Hz 仅作为已观测的显示条件；没有同一交互的跨屏证据时，明确标记刷新率对缺失过渡的因果关系未确认。最终将结果拆成系统 UI 开关、系统 API、Obsidian 媒体查询、该次 UI 动画轨道四项，回答是否有辅助功能开关实际生效；若开关都关且轨道缺失，只定位到被测应用交互，不替用户更改设置或宣称所有软件同一根因。

## 验证与归因

- 同一图标 hover 出现非零 opacity 轨道，而设置对话框出现/关闭没有 opacity 轨道：报告这两处行为不同，不能称为全局禁用。若轨道在两块屏都存在但 60 Hz 更卡，报告动画存在、观感差异与刷新率一致，不将刷新率认定为唯一原因。
- 若系统设置 UI 与已测系统 API 都显示关闭，而 Obsidian 的 renderer 报告 `reduceMotion: true`，将差异定位为应用运行时报告不一致，保留缓存或应用行为原因未知，不重启应用或强制开关。若 renderer 也为 `false`，不能再将被测过渡缺失归咎于「减弱动态效果」开关；报告该交互实际计算样式和轨道。没有旧版本同动作对照，不归因于升级。若运行时观测失败，只报告已测设置、静态样式和仍未知的动画实例，不推荐盲改设置。
