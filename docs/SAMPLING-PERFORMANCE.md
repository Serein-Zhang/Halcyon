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

基线是在 `db2779e` 的工作树上、本轮编辑前复制的 `Sources/MistCore` 和 `Sources/CSMC`，包含上一轮 HID 优化；与修改后版本使用同一测试程序及工具链。每个采样组做五组前后配对，交替版本和采样组顺序；每次起独立进程，预热 10 次、计时 24 次连续快照。墙钟为单调时钟，CPU 为 `getrusage` 用户态加内核态时间增量，峰值 RSS 是测试进程的高水位（包括预热），不是 App 常驻内存。表中均为各版本五轮中位数，括号为观察范围。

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
Scripts/build-sampling-benchmark.sh /path/to/before/Sources /tmp/halcyon-before
Scripts/build-sampling-benchmark.sh Sources /tmp/halcyon-after
/tmp/halcyon-before/benchmark-sampling smc 24
/tmp/halcyon-after/benchmark-sampling smc 24
# 交替版本顺序复测 smc、full；测试程序输出 CSV。

swift test --disable-automatic-resolution --filter 'MistCoreTests|PanelStateTests|AppModelTests'
xcrun clang++ -std=c++14 -Wall -Wextra -Werror -fno-exceptions -fno-rtti \
  -I Sources/CSMC/include Sources/CSMC/SMCTelemetry.cpp \
  Tests/CSMCTelemetryTests/SMCTelemetryTests.cpp -o /tmp/halcyon-smc-tests
/tmp/halcyon-smc-tests
```

原生假传输测试及 86 项筛选的 Swift 测试通过。基线哈希（SHA-256）：`MistCore/HardwareMonitor.swift` 为 `072ef1f41dde3689c33402d207bc7a5fd87062eb6cbec15d7f28af6a63153388`，`MistCore/SMCConnection.swift` 为 `3f59bb6e4f6c52e6d218d3914d13d172c87e1db4ad8aa8c35621ac9e231ace85`。
