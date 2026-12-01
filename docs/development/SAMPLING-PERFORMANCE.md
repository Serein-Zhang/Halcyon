# 采样性能记录

## 2026-11-29：SMC 风扇与功耗只读采样

**范围。** `HardwareMonitor.snapshot` 中的 `FNum`、各风扇的实测/最小/最大/目标转速及 `PSTR`、`PDTR`。`CSMC/SMCTelemetry.cpp` 通过 C ABI 直接返回数值，省去热路径上逐键构造 Swift 字符串和字节数组。C++14，只使用系统工具链。UI、采样频率、告警、原始温度键、助手协议及 SMC 写入路径不变。

**缓存边界。** 只缓存成功读取且受支持的键类型和长度；每轮重新读取实际值。按连接管理缓存，重连清空；读取失败仅使该键的元数据失效，长度不匹配时同轮重查一次。真实零值仍有效，无法读取或超范围时仍不可用。假传输测试区分两种风扇编码，覆盖坏元数据、零值、重连、故障恢复和缺失键。两个风扇、两个功率键均可读时，11 个 SMC 键在缓存暖机后由 **22 次降到 11 次 IOKit 调用**；这是按旧/新代码调用路径和假传输计数得出的，不是实机跟踪到的调用数。冷启动不减少读取次数。

### 定位基线

`Mac17,9`（arm64）、macOS 27.3、Swift 6.4.2。同机以每进程 10 次预热、96 次连续快照取基线；各组记录到 3–4 轮完整结果。所有模式都包含主温度，分组差值用于定位，不等同于独立函数计时。

| 只读采样组 | 墙钟时间中位数 / 次 | 进程 CPU 时间中位数 / 次 |
| --- | ---: | ---: |
| 仅主温度、热压力（`core`） | 30.58 ms | 1.309 ms |
| 基础 + 风扇、SMC 功耗（`smc`） | 33.27 ms | 1.718 ms |
| 基础 + 附加 HID 传感器（`hid`） | 37.07 ms | 1.684 ms |
| 基础 + 系统指标（`system`） | 32.04 ms | 2.081 ms |
| 完整采样（`full`，含电池，不枚举原始温度键） | 40.19 ms | 3.224 ms |

仅主温度的墙钟耗时已占完整快照的大部分。SMC 不是最大耗时来源，但存在可直接去掉的往返。没有为加速而减少温度读数或改变其顺序。

### 前后对比

基线是在 `db2779e` 的工作树上、本轮编辑前复制的 `Sources/MistCore`（现 `Sources/HalcyonPlatform`）和 `Sources/CSMC`，包含上一轮 HID 优化；与修改后版本使用同一测试程序及工具链。每个采样组做五组前后配对，交替版本和采样组顺序；每次起独立进程，预热 10 次、计时 24 次连续快照。墙钟为单调时钟，CPU 为 `getrusage` 用户态加内核态时间增量，峰值 RSS 是测试进程的高水位（包括预热），不是 App 常驻内存。表中均为各版本五轮中位数，括号为观察范围。

| 采样组 | 指标 | 修改前 | 修改后 | 中位数变化 |
| --- | --- | ---: | ---: | ---: |
| 主温度 + SMC | CPU / 次 | 1.721 ms（1.657–1.782） | 1.603 ms（1.515–1.690） | −6.84% |
| 主温度 + SMC | 墙钟 / 次 | 32.90 ms（32.47–33.79） | 32.66 ms（32.39–34.00） | −0.74% |
| 主温度 + SMC | 峰值 RSS | 7152 KiB | 7104 KiB | −48 KiB |
| 完整采样 | CPU / 次 | 3.101 ms（3.070–3.173） | 2.991 ms（2.952–3.219） | −3.53% |
| 完整采样 | 墙钟 / 次 | 39.56 ms（38.97–40.08） | 39.99 ms（39.56–41.29） | +1.09% |
| 完整采样 | 峰值 RSS | 9232 KiB | 9264 KiB | +32 KiB |

两组的 CPU 时间均是五组配对中三组下降、两组上升。结果支持减少了确定的 SMC 重复工作，CPU 中位数降低，但不能据此断言完整采样延迟或内存稳定改善。前后每轮 24 次主温度、48 台次实测转速、48 台次转速范围和 48 台次目标转速均可读；两路功率各 24 次均可读，列出的温度传感器次数也一致。实时数值随机器负载变化，不比对数值相等。未测常驻 App 的 CPU、功耗、唤醒、UI 刷新或其他型号；没有启动助手或写入 SMC。

### 复测

保留修改前后的两个 `Sources` 目录，用本目录的基准脚本分别构建。Swift 使用 `-O -whole-module-optimization`，C/C++ 使用 `-O2`。不要同时运行两套基准。

```sh
Scripts/bench/build-sampling-benchmark.sh /path/to/before/Sources /tmp/halcyon-before
Scripts/bench/build-sampling-benchmark.sh Sources /tmp/halcyon-after
/tmp/halcyon-before/benchmark-sampling smc 24
/tmp/halcyon-after/benchmark-sampling smc 24
# 交替版本顺序复测 smc、full；测试程序输出 CSV。

swift test --disable-automatic-resolution --filter 'HalcyonPlatformTests|PanelStateTests|AppModelTests'
xcrun clang++ -std=c++14 -Wall -Wextra -Werror -fno-exceptions -fno-rtti \
  -I Sources/CSMC/include Sources/CSMC/SMCTelemetry.cpp \
  Tests/CSMCTelemetryTests/SMCTelemetryTests.cpp -o /tmp/halcyon-smc-tests
/tmp/halcyon-smc-tests
```

原生假传输测试及 86 项筛选的 Swift 测试通过。基线哈希（SHA-256）：`HalcyonPlatform/HardwareMonitor.swift`（当时目录名为 `MistCore`）为 `072ef1f41dde3689c33402d207bc7a5fd87062eb6cbec15d7f28af6a63153388`，`HalcyonPlatform/SMCConnection.swift`（当时目录名为 `MistCore`）为 `3f59bb6e4f6c52e6d218d3914d13d172c87e1db4ad8aa8c35621ac9e231ace85`。

## 2026-11-29：主窗口关闭后的界面开销

**问题。** 主窗口关闭后不释放（`isReleasedWhenClosed = false`），详情页的 SwiftUI 视图仍订阅 `PanelState` 和 `AppModel`。打开过一次主窗口后，每次采样都会继续重算并布局最后停留的页面（图表、滚动读数）；最后停留在性能页时，关闭窗口后的 CPU 与窗口可见时相当，内存也不回落。另有两处每次布局都重复的工作：`RollingTextView.Layout` 逐字符调用 `NSString.size(withAttributes:)`，`BrandMark.glyphPath` 每次都重做路径布尔并集。

**修改。**

- `AppModel.mainWindowIsOpen`：`showMainWindow` 在置前窗口的同一轮运行循环里设为真，`windowWillClose` 设为假；窗口关闭时详情栏换成空视图。遮挡和最小化不卸载，以免回到窗口时先看到空白页。关闭窗口会重置页面里的浏览状态（滚动位置、展开的行）；编辑都在表单 sheet 中进行，sheet 打开时窗口不能关闭。
- `TextWidthCache`：按字体与文本缓存宽度，未命中时仍用原来的测量方式，最多 1024 项，超出后整体清空。
- `BrandMark`：单位图块中的路径只计算一次，之后只做缩放平移，几何不变。

**测量方法。** 在 scratchpad 中复制源码，给副本加一个按环境变量轮换页面、记录 `getrusage` CPU 和 `phys_footprint` 的钩子（不提交）。构建为 ad-hoc 签名、不含后台助手，许可存储改为内存实现以免访问钥匙串，用 `CFFIXED_USER_HOME` 隔离偏好设置；运行前后真实偏好设置的哈希一致。助手的代码签名要求拒绝该构建，测量期间没有写入 SMC 或改变风扇状态。`Mac17,9`，macOS 27.3，默认 2 秒采样。每步 20 秒，修改前后交替各运行两轮；“头 2 秒”为切页后头两秒的 CPU 百分比之和，其余为之后 18 秒的平均值。

| 场景 | 修改前（两轮） | 修改后（两轮） |
| --- | ---: | ---: |
| 性能页关闭后，平均 CPU | 3.7% / 4.2% | 1.8% / 1.5% |
| 传感器页关闭后，平均 CPU | 4.1% / 3.3% | 1.7% / 1.7% |
| 总览页关闭后，平均 CPU | 2.6% / 2.1% | 1.7% / 1.7% |
| 从未打开主窗口，平均 CPU | 2.0% / 2.1% | 2.0% / 1.8% |
| 性能页关闭后，内存 | 151 / 77 MB | 59 / 59 MB |
| 进入性能页，头 2 秒 | 74 / 69 | 24 / 17 |
| 进入总览页，头 2 秒 | 43 / 28 | 7 / 7 |
| 性能页可见时，平均 CPU | 3.8% / 4.1% | 3.5% / 3.2% |

关闭窗口后的开销回到与从未打开时相同的水平。页面可见时的稳态只有小幅变化，剩余开销主要来自 SwiftUI 与 Swift Charts 的布局和绘制。采样还观察到，外部辅助功能客户端在新窗口出现时遍历界面树，会带来数百毫秒的主线程开销；这部分取决于用户安装的工具，没有修改。未测：常驻正式签名版本、遮挡或最小化状态、其他机型、耗电与唤醒次数。

## 2026-12-01：按样本变化刷新视图

采样历史、状态词、SMC 全键读取状态和硬件快照独立发布。历史仍就地追加；状态词、全键读取状态和历史设置没有变化时不通知。macOS 14 及以上，旧的 SwiftUI 属性读取按实际读取值跟踪；macOS 13 保留原有整体通知，迁移后的子视图也可直接订阅独立源。

**方法。** 在 arm64、macOS 27.3、Swift 6.4.2 的同一台机器上，使用 `SamplingRefreshProbeTests` 的离屏 `NSHostingView`。挂载四个探针，分别代表导航外壳（只读页面与风扇控制状态）、只读状态词、只读历史、只读当前快照。不创建窗口，不读取硬件。每次写入两秒间隔的夹具样本，处理更新并布局；主温度在 40–49 °C 内变动，状态词保持不变。预热 16 次，每次测量为五组、每组 48 次。`CLOCK_THREAD_CPUTIME_ID` 计主线程 CPU，含接受样本、通知和离屏布局，不是墙钟时间。基线是分离发布前、已恢复状态词与定宽改动的版本；前后沿用同一探针与样本。

| 指标 | 修改前 | 修改后 |
|---|---:|---:|
| 导航外壳 `body` 计算 / 次 | 1 | 0 |
| 状态词 `body` 计算 / 次（词及原因未变） | 1 | 0 |
| 历史 `body` 计算 / 次 | 1 | 1 |
| 快照 `body` 计算 / 次 | 1 | 1 |
| 主线程 CPU / 次，五组中位数（范围） | 300.76 µs（190.02–378.79） | 155.23 µs（142.06–173.83） |

测量段四个探针合计从每次 4 次重算降至 2 次。段后把热压力改为 `.fair`，状态词视图随即重算 1 次。另一次独立后置运行的 CPU 中位数为 203.33 µs；CPU 数值会随当时环境波动。探针未测产品页面的实际布局、活跃风扇曲线、长期常驻 CPU 或 macOS 13；不能将这些数值与产品 CPU 预算直接比较。

```sh
HALCYON_REFRESH_PROBE=1 swift test --filter SamplingRefreshProbeTests
# 已有最新测试产物时可加 --skip-build；比较两版时均单独运行探针。
```
