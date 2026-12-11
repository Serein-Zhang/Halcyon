# 编写扩展

扩展（插件）是你自行编写的可执行程序；清晏按设定间隔启动它，传入一份 JSON 请求，再把它输出的 JSON 用清晏组件显示。扩展不是沙盒程序：信任前请检查完整代码及它会调用的文件。

## 五分钟快速开始

1. 打开侧栏「扩展」，选择「新建示例扩展」。清晏会把示例复制到扩展文件夹，并避免示例的文件夹名和 `id` 与现有扩展重复。
2. 在示例扩展卡片点击「在访达中显示」，打开示例文件夹，先查看 `manifest.json` 和入口脚本。你可以修改名称、文案、读数和动作；入口文件必须保持可执行。
3. 回到清晏，在扩展卡片点「检查并信任…」。检查名称、作者、入口、运行间隔、是否接收读数及文件夹路径后，选择「信任并启用」。确认后会立即运行一次。
4. 在扩展卡片查看输出；需要在菜单栏面板显示时，打开「在菜单栏面板显示」开关。

也可以先手写一个最小 zsh 扩展：

```zsh
#!/bin/zsh
if [[ "${HALCYON_LOCALE:-en}" == "zh-Hans" ]]; then
  printf '%s\n' '{"schema":1,"status":"ok","summary":"示例已运行","items":[{"type":"text","text":"你好，来自 zsh 扩展。"}]}'
else
  printf '%s\n' '{"schema":1,"status":"ok","summary":"Extension ready","items":[{"type":"text","text":"Hello from a zsh extension."}]}'
fi
```

把它保存为 `run.sh`，运行 `chmod +x run.sh`，再写入同目录的 `manifest.json`：

```json
{
  "schema": 1,
  "id": "local.hello",
  "name": { "zh-Hans": "你好扩展", "en": "Hello extension" },
  "version": "1.0.0",
  "entry": "run.sh",
  "interval": 300
}
```

将这两个文件放进扩展根目录下的独立子文件夹，然后在「扩展」页点「重新载入」。首次使用或文件变更后，先点「检查并信任…」核对详情，再按状态选择「信任并启用」或「重新信任」。更多可运行示例见本文末尾。

## 目录与安装位置

用户扩展放在 `~/Library/Application Support/Halcyon/Extensions/`。根目录下每个直接子文件夹只要包含 `manifest.json` 就会被识别；文件夹名不限，没有清单的子文件夹和根目录里的普通文件会忽略。指向文件夹的符号链接也会按其解析后的真实路径处理。

```text
~/Library/Application Support/Halcyon/Extensions/
└── MyExtension/
    ├── manifest.json
    ├── run.sh
    └── 其他由扩展使用的文件
```

每个扩展可写入自己的数据目录 `~/Library/Application Support/Halcyon/ExtensionData/<id>/`，路径由 `HALCYON_EXTENSION_DATA_DIR` 提供。清晏会在运行前按需创建该目录；移除扩展文件夹不会自动删除其中的数据。

## 编写 manifest.json

文件必须是 UTF-8 编码的 JSON 对象，当前清单版本为 `schema: 1`。未知字段会被忽略，字段校验失败时会逐条说明原因。

| 字段 | 类型 | 必填 | 规则 |
|---|---|---:|---|
| `schema` | 整数 | 是 | 必须为 `1`。 |
| `id` | 字符串 | 是 | 小写；符合 `^[a-z0-9]+([.-][a-z0-9]+)*$`；最多 100 字符；必须全局唯一。重复时两个同 ID 扩展都会无效。 |
| `name` | 字符串或语言到字符串的对象 | 是 | 按当前语言（`zh-Hans`/`en`）、`en`、再按键排序的第一项取值；不可为空，最多 60 字符。 |
| `version` | 字符串 | 是 | 1–32 字符。 |
| `description` | 与 `name` 相同 | 否 | 最多 300 字符。 |
| `author` | 字符串 | 否 | 最多 80 字符。 |
| `entry` | 字符串 | 是 | 扩展目录内的相对路径；不能是绝对路径或含 `..` 路径组件；解析符号链接后仍须位于扩展目录内；必须是当前用户可执行的普通文件。脚本需有正确的 shebang。 |
| `arguments` | 字符串数组 | 否 | 最多 16 项，每项最多 256 字符。清晏将它们原样作为参数追加到 argv，不经 shell。 |
| `interval` | 整数 | 否 | 默认 60 秒；`0` 表示只在手动刷新或启用时运行；其他值为 5–86400 秒。较大的间隔可减少频繁启动。 |
| `timeout` | 整数 | 否 | 默认 10 秒；范围 1–60 秒。超时会结束该扩展的进程组。 |
| `readings` | 布尔 | 否 | 默认 `false`。设为 `true` 时，请求会带上可用的清晏读数；不可用的读数仍为 `null`。 |
| `symbol` | 字符串 | 否 | SF Symbol 名称；名称不存在时使用 `puzzlepiece.extension`。 |

## 运行方式与环境变量

清晏直接执行 `entry` 文件，不经 shell、不提权、不通过风扇后台助手；工作目录是扩展文件夹。入口需自行处理标准输入中的请求 JSON，并只把一份 schema 1 JSON 结果写到标准输出。不要把日志或调试文字写到标准输出；可将诊断信息写到标准错误。

清晏仅提供下列环境变量，不继承自身的其他环境变量：

| 环境变量 | 含义 |
|---|---|
| `PATH` | `/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin`。扩展依赖的解释器和工具必须在目标用户机器上存在。 |
| `HOME`、`USER`、`LOGNAME`、`TMPDIR` | 当前用户及临时目录信息。 |
| `LANG` | 随界面语言设置为 `zh_CN.UTF-8` 或 `en_US.UTF-8`。 |
| `HALCYON_VERSION` | 清晏版本；未打包的开发版可能是 `unknown`。 |
| `HALCYON_LOCALE` | `zh-Hans` 或 `en`。扩展自行选择输出语言，清晏不会翻译扩展文案。 |
| `HALCYON_EXTENSION_ID` | 当前扩展的 `id`。 |
| `HALCYON_EXTENSION_DIR` | 扩展文件夹的绝对路径。 |
| `HALCYON_EXTENSION_DATA_DIR` | 当前扩展私有可写数据目录。 |
| `HALCYON_TRIGGER` | `schedule`（定时）、`manual`（手动运行）或 `action`（按动作按钮）。 |
| `HALCYON_ACTION` | 仅动作触发时提供；值为被点击动作的 `id`。 |

启用（含确认信任）、重新载入和手动「立即运行」时会立即运行一次；之后按 `interval` 定时运行。`interval: 0` 不做定时运行。同一扩展不会并发运行，全局最多同时运行 4 个扩展；清晏退出、扩展停用或模块关闭时会结束相应进程组。

## 标准输入请求

每次运行会收到一份 JSON 请求，写完后关闭标准输入。`action` 只在动作触发时有字符串值，其他触发为 `null`；`readings` 只有 `manifest.json` 设置了 `readings: true` 且清晏能提供数据时才是对象，其余情况为 `null`。请求例子：

```json
{
  "schema": 1,
  "trigger": "schedule",
  "action": null,
  "locale": "zh-Hans",
  "halcyonVersion": "1.2.0",
  "readings": {
    "sampledAt": "2026-12-11T12:00:00Z",
    "cpu": { "usage": 0.25 },
    "memory": { "usedBytes": 8824815616, "totalBytes": 17179869184 },
    "temperature": { "celsius": 62.5, "source": "PMU tdie1" },
    "thermalPressure": "nominal",
    "fans": { "state": "available", "items": [{ "index": 0, "rpm": 0 }, { "index": 1, "rpm": null }] },
    "power": { "systemWatts": null },
    "battery": { "state": "present", "level": 0.72, "charging": true, "pluggedIn": true }
  }
}
```

### readings 字段

未申请读数、尚无采样或无法提供样本时，整个 `readings` 为 `null`。有样本时下列字段均存在；单个不可读值以 `null` 表示。不会为扩展额外启动硬件采样。`0` 是有效读数（例如真实的 0 RPM），不可把未知值改成 0。

| JSON 路径 | 类型、单位与取值 | 何时为 `null` |
|---|---|---|
| `readings.sampledAt` | 字符串；UTC ISO 8601 采样时间 | `readings` 非空时一定有值。 |
| `readings.cpu.usage` | 数字，`0…1`；整机 CPU 忙碌比例 | 性能组未采样、首份采样尚无计数器差值或读取失败。 |
| `readings.memory.usedBytes` | 整数，字节；内存使用量 | 性能组未采样或该指标不可读。 |
| `readings.memory.totalBytes` | 整数，字节；内存总量 | 性能组未采样或该指标不可读。 |
| `readings.temperature.celsius` | 数字，°C；硬件快照的固定芯片参照温度，不是用户自选主温度 | 未取得固定参照温度。 |
| `readings.temperature.source` | 字符串；单一物理读数的传感器名或 SMC FourCC | 无温度或既有读数没有单一物理来源。 |
| `readings.thermalPressure` | `nominal` / `fair` / `serious` / `critical`；系统热压力，不是温度 | 系统返回未知热压力。 |
| `readings.fans.state` | `available`（数量已知，不保证每台风扇都能读到转速）/ `fanless`（确认无风扇）/ `unavailable`（有接口但数量不可读）/ `unsupported`（没有支持的接口）/ `notSampled`（未采样） | `readings` 非空时一定有值。 |
| `readings.fans.items` | 数组；`available` 时包含风扇对象，`fanless` 时为空数组 | `unavailable`、`unsupported` 或 `notSampled`。 |
| `readings.fans.items[].index` | 整数；从 0 开始的风扇索引 | 风扇对象存在时一定有值。 |
| `readings.fans.items[].rpm` | 数字，RPM；真实的 0 RPM 保留为 `0` | 该风扇当前转速不可读。 |
| `readings.power.systemWatts` | 数字，W；整机 SMC 功耗 `PSTR` | 机型不支持、未采样或无法取得有效值。 |
| `readings.battery.state` | `present`（有电池）/ `absent`（无电池）/ `unreadable`（存在但状态不可读）/ `notSampled`（未采样） | `readings` 非空时一定有值。 |
| `readings.battery.level` | 数字，`0…1`；电池电量比例 | 无电池、未采样或电量不可读。 |
| `readings.battery.charging` | 布尔值；电池是否在充电 | 无电池、未采样或充电状态不可读。 |
| `readings.battery.pluggedIn` | 布尔值；电池报告的外部电源接入状态 | 无电池、未采样或外部电源状态不可读。 |

## 输出格式与条目

标准输出必须是一个合法 JSON 对象，顶层 `schema` 必须为 `1`。不输出 JSON 以外的说明文字。

```json
{
  "schema": 1,
  "status": "ok",
  "summary": "62 °C",
  "items": [
    { "type": "value", "label": "GPU 温度", "value": 62.5, "unit": "°C", "status": "ok" },
    { "type": "meter", "label": "磁盘已用", "value": 0.42, "detail": "210 / 500 GB", "status": "warn" },
    { "type": "text", "text": "说明文字", "secondary": true },
    { "type": "list", "rows": [{ "label": "en0", "value": "192.168.1.8", "status": "ok" }] },
    { "type": "action", "id": "clear-cache", "title": "清理缓存", "confirm": "确定清理吗？", "destructive": true }
  ]
}
```

| 条目 | 字段与规则 |
|---|---|
| `value` | `label` 必填；`value` 可为数字、字符串或 `null`；`unit`、`status` 可选。`null` 表示未知，界面显示「—」，不是 0。 |
| `meter` | `label` 必填；`value` 为 `0…1` 的数字或 `null`；越界的条目无效。`detail`、`status` 可选。 |
| `text` | `text` 必填，最多 2000 字符；`secondary` 可选布尔值。 |
| `list` | `rows` 最多 50 行；每行 `label` 必填，`value` 可为字符串、数字或 `null`，`status` 可选。 |
| `action` | `id` 符合 `^[A-Za-z0-9._-]{1,64}$`；`title` 必填。`confirm` 可选；提供时，点击按钮前会显示其确认文字。`destructive` 可选布尔值。 |

顶层 `status` 可为 `ok`、`warn`、`bad`、`unknown`，缺省为 `unknown`。`items` 可省略，最多 50 项。字符串超长会截断；未知类型或单项不合法时会跳过该项并在卡片上标明「跳过 N 项」，其他有效输出仍会显示；顶层不合法则本次运行失败。

### 动作按钮

用户点击 `action` 条目后，清晏会再次运行入口，设置 `HALCYON_TRIGGER=action` 和 `HALCYON_ACTION=<id>`，并在请求中放入相同的动作标识。扩展应按 `HALCYON_ACTION` 执行相应操作；这次运行的新输出会替换当前结果。若动作会删除或改写数据，使用 `confirm` 写清将发生什么；确认框不能撤销扩展自身造成的副作用。

### 菜单栏面板的 summary

顶层可提供 `summary`，最多 40 个字符，用作菜单栏面板该扩展的一行简要读数。它适合放一项最重要、易扫读的状态；省略时没有扩展自定义摘要。每张扩展卡片上的「在菜单栏面板显示」开关单独控制是否显示该行，不影响扩展页结果。

## 调试与检查

先用 `--check-extension` 检查清单与入口；加 `--run` 会实际执行一次扩展并校验输出。终端中的 `--run` 是你明确发起的运行，不读取或写入清晏的信任记录；请只对自己检查过的代码运行。

已安装应用的调用方式：

```sh
/Applications/Halcyon.app/Contents/MacOS/Halcyon --check-extension "$HOME/Library/Application Support/Halcyon/Extensions/MyExtension"
/Applications/Halcyon.app/Contents/MacOS/Halcyon --check-extension "$HOME/Library/Application Support/Halcyon/Extensions/MyExtension" --run
/Applications/Halcyon.app/Contents/MacOS/Halcyon --check-extension "$HOME/Library/Application Support/Halcyon/Extensions/MyExtension" --run --action increment-count
```

在仓库开发时，从仓库根目录运行：

```sh
swift run Halcyon --check-extension "$HOME/Library/Application Support/Halcyon/Extensions/MyExtension"
swift run Halcyon --check-extension "$HOME/Library/Application Support/Halcyon/Extensions/MyExtension" --run --action increment-count
```

检查命令不打开 GUI；普通检查不运行扩展。`--run` 才会执行入口。校验成功退出码为 `0`，清单或结果不合格为 `1`，用法错误为 `64`。`readings: true` 时，CLI 可做一次只读基线采样；无法提供读数时传入 `null` 并说明。

## 信任、安全与限制

扩展是独立进程，但**不是沙盒**：它以当前用户的普通权限运行，能够读取、修改或删除该用户可访问的文件，也能联网。只信任你检查过的代码及其依赖；不要因为指纹匹配就把扩展当作安全程序。

信任指纹是 `SHA-256(manifest.json 字节 || 0x00 || 入口文件字节)`。它只覆盖清单和入口文件，不覆盖入口读取、导入或启动的其他文件；这些依赖文件变化不会单独改变指纹。清单或入口变化后，扩展卡片显示「内容已改动」并停止运行；点「检查并信任…」查看当前详情，确认后点「重新信任」，恢复原先的启用状态。确认前检查完整扩展目录、脚本调用的程序和它会读写的文件。

确认时会展示扩展名称、`id`、版本、作者、目录路径、入口、运行间隔、是否读取读数、是否来自互联网，并提示其运行权限。若 `manifest.json` 或入口带有 macOS 的 `com.apple.quarantine` 标记，清晏会提示它来自互联网下载；清晏不会移除该标记。清晏不会把风扇控制或后台助手接口提供给扩展，扩展运行不经过后台助手，也不提权。

单次标准输出上限为 256 KiB，超出后清晏会结束进程组并判失败；标准错误仅保留末尾 8 KiB 用于显示。退出码非零、超时、输出不是合法 schema 1 JSON 都会使本次运行失败。扩展自己产生的文件操作、删除和网络请求由扩展作者负责，清晏不替扩展撤销这些副作用。

## 限制与常见问题

- **扩展没有出现在列表中？** 检查它是否是扩展根目录的直接子文件夹，并确认该文件夹内有拼写正确的 `manifest.json`。
- **清单或入口校验失败？** 用 `--check-extension` 查看逐条原因；检查 `id` 是否重复、`entry` 是否为目录内相对路径，以及入口文件是否可执行并带正确的 shebang。
- **运行结果为空或失败？** 标准输出只能包含一份 JSON；将调试文字写入标准错误。检查入口退出码、输出 schema 和 `timeout`，再用 `--run` 查看解析结果及错误信息。
- **读数显示「—」？** `readings` 可能为 `null`，或某个字段不可读。清晏不会为了扩展额外采样；按字段表保留 `null`，不要改写成 `0`。
- **动作没有按预期执行？** 确认 `action.id` 与入口处理的 `HALCYON_ACTION` 完全一致；动作每次都会重新启动入口，且新输出会替换旧结果。
- **摘要没有出现在菜单栏面板？** 确认输出含不超过 40 字符的 `summary`，并打开对应扩展卡片上的「在菜单栏面板显示」开关。

## 完整示例

### zsh

这是只输出一条文本的最小可执行示例，不依赖额外工具：

```zsh
#!/bin/zsh
if [[ "${HALCYON_LOCALE:-en}" == "zh-Hans" ]]; then
  printf '%s\n' '{"schema":1,"status":"ok","summary":"zsh 示例已运行","items":[{"type":"text","text":"你好，来自 zsh 扩展。"}]}'
else
  printf '%s\n' '{"schema":1,"status":"ok","summary":"zsh example ready","items":[{"type":"text","text":"Hello from a zsh extension."}]}'
fi
```

### Python

Python 不是清晏自带依赖；只有在用户机器装有 `python3` 时才能使用此示例。它从请求读取固定芯片温度，缺失或不可读时输出 JSON `null`，并保留真实的 `0`：

```python
#!/usr/bin/env python3
import json
import sys

request = json.load(sys.stdin)
readings = request.get("readings")
temperature = None
if isinstance(readings, dict):
    temperature_data = readings.get("temperature")
    if isinstance(temperature_data, dict):
        candidate = temperature_data.get("celsius")
        if isinstance(candidate, (int, float)) and not isinstance(candidate, bool):
            temperature = candidate

chinese = request.get("locale") == "zh-Hans"
if temperature is None:
    summary = "温度未知" if chinese else "Temperature unknown"
    label = "固定芯片温度" if chinese else "Fixed chip temperature"
    text = "本次没有可用温度读数。" if chinese else "No temperature reading is available."
else:
    summary = f"{temperature:g} °C"
    label = "固定芯片温度" if chinese else "Fixed chip temperature"
    text = "数值来自当前请求中的读数。" if chinese else "Value from the current request."

result = {
    "schema": 1,
    "status": "unknown" if temperature is None else "ok",
    "summary": summary[:40],
    "items": [
        {
            "type": "value",
            "label": label,
            "value": temperature,
            "unit": "°C",
            "status": "unknown" if temperature is None else "ok",
        },
        {"type": "text", "text": text, "secondary": True},
        {
            "type": "action",
            "id": "refresh",
            "title": "重新运行" if chinese else "Run again",
            "confirm": "再次运行此扩展？" if chinese else "Run this extension again?",
        },
    ],
}
sys.stdout.write(json.dumps(result, ensure_ascii=False, separators=(",", ":")) + "\n")
```

示例只使用清晏传入的请求；不需要时可将 `readings` 设为 `false`，或对 `readings` 为 `null` 和单字段为 `null` 的情况分别处理。