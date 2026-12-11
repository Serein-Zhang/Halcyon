#!/bin/zsh
set -eu

data_dir="${HALCYON_EXTENSION_DATA_DIR:?Halcyon did not provide HALCYON_EXTENSION_DATA_DIR}"
mkdir -p "$data_dir"

counter_file="$data_dir/action-count"
count=0
if [[ -f "$counter_file" ]]; then
  count="$(cat "$counter_file")"
fi
if [[ "$count" != <-> || ${#count} -gt 9 ]]; then
  count=0
fi
count=$((10#$count))

if [[ "${HALCYON_TRIGGER:-}" == "action" && "${HALCYON_ACTION:-}" == "increment-count" ]]; then
  count=$((count + 1))
  printf '%s\n' "$count" > "$counter_file"
fi

osascript -l JavaScript -e '
function run(argv) {
  ObjC.import("Foundation");
  var input = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
  var requestText = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(input, $.NSUTF8StringEncoding));
  var request = JSON.parse(requestText);
  var chinese = argv[0] === "zh-Hans";
  var count = Number(argv[1]);
  var readings = request.readings;
  var temperature = null;
  var cpuUsage = null;
  var fanRows = [];

  if (readings && readings.temperature && typeof readings.temperature.celsius === "number" && isFinite(readings.temperature.celsius)) {
    temperature = readings.temperature.celsius;
  }
  if (readings && readings.cpu && typeof readings.cpu.usage === "number" && isFinite(readings.cpu.usage) && readings.cpu.usage >= 0 && readings.cpu.usage <= 1) {
    cpuUsage = readings.cpu.usage;
  }
  if (readings && readings.fans && Array.isArray(readings.fans.items)) {
    for (var i = 0; i < readings.fans.items.length; i += 1) {
      var fan = readings.fans.items[i];
      fanRows.push({
        label: (chinese ? "风扇 " : "Fan ") + (fan.index + 1),
        value: typeof fan.rpm === "number" && isFinite(fan.rpm) ? fan.rpm : null,
        status: typeof fan.rpm === "number" && isFinite(fan.rpm) ? "ok" : "unknown"
      });
    }
  }
  if (fanRows.length === 0) {
    var fanState = readings && readings.fans ? readings.fans.state : "notSampled";
    var stateText = {
      available: chinese ? "有风扇" : "Fans available",
      fanless: chinese ? "无风扇" : "Fanless",
      unavailable: chinese ? "数量不可读" : "Count unavailable",
      unsupported: chinese ? "不支持" : "Unsupported",
      notSampled: chinese ? "未采样" : "Not sampled"
    }[fanState] || (chinese ? "未知" : "Unknown");
    fanRows.push({ label: chinese ? "风扇状态" : "Fan state", value: stateText });
  }

  var summary = temperature === null
    ? (chinese ? "温度 —" : "Temp —")
    : (chinese ? "温度 " : "Temp ") + (Math.round(temperature * 10) / 10) + " °C";
  var meterDetail = cpuUsage === null
    ? (chinese ? "暂无读数" : "No reading")
    : Math.round(cpuUsage * 100) + "%";
  var output = {
    schema: 1,
    status: temperature === null ? "unknown" : "ok",
    summary: summary,
    items: [
      {
        type: "value",
        label: chinese ? "固定芯片温度" : "Fixed chip temperature",
        value: temperature,
        unit: "°C",
        status: temperature === null ? "unknown" : "ok"
      },
      {
        type: "meter",
        label: chinese ? "CPU 使用率" : "CPU usage",
        value: cpuUsage,
        detail: meterDetail,
        status: cpuUsage === null ? "unknown" : "ok"
      },
      { type: "list", rows: fanRows },
      {
        type: "text",
        text: (chinese ? "动作已运行次数：" : "Action runs: ") + count,
        secondary: true
      },
      {
        type: "action",
        id: "increment-count",
        title: chinese ? "增加动作计数" : "Increment action count",
        confirm: chinese ? "将动作计数加一并保存到扩展数据目录。" : "Increment the counter and save it in the extension data folder.",
        destructive: false
      }
    ]
  };
  return JSON.stringify(output);
}' "${HALCYON_LOCALE:-en}" "$count"
