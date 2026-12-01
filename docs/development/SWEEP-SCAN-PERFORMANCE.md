# 拂尘扫描：可复现的本机对照

「冷扫」表示没有应用索引，不表示 OS 文件缓存已清空；「重扫」是同一范围由另一进程读取已落盘的索引。计时不把带时间的只读预览计作结果。

## 结果

**没有快过空间透镜。** 按「密封 System 加 Data，去掉重复 firmlink」口径，本次纯扫描启动命令在 90.01 秒仍未完成；以空间透镜对照的 28–30 秒区间上沿计，墙钟至少多 60.01 秒，距 23 秒验收线至少多 67.01 秒。Data-only 同样在 90.01 秒限时未完成。两组未产生可比较的完整用量或重扫结果，不能把截止时间当作完成时间。

| 工作集 | 上一版冷扫 / 跨进程重扫（秒） | 本版冷扫（秒） | 本版跨进程重扫（秒） | 单线程裸 `fts`（秒） | `du -skx`（秒） | 空间透镜（秒） |
|---|---:|---:|---:|---:|---:|---:|
| `Application Support/Autodesk` | 6.486 / 5.259 | 7.232 | 1.579 | 3.176 | 6.902 | 不支持此目录口径 |
| 密封 System + Data（不重复遍历 firmlink） | 未测，旧基准不能按 `f_fsid` 隔离 | 90.01，超时 | 未测，冷扫没落盘 | 90 秒超时 | 同 `st_dev`，无合计 | 28–30 |
| 产品 `.startupVolume`（仅 Data） | 未测 | 90.01，超时 | 未测，冷扫没落盘 | 未单测 | 90 秒超时 | 无同口径结果 |

Autodesk 同机重测上一版 `42749bb` 与本版：均为 **235,070 项、分配 26,964,492,288 字节、逻辑 26,307,488,543 字节**，无拒访、不可读或跳卷；`du` 的分配量一致。冷扫较上一版慢 0.747 秒，较本轮裸 `fts` 慢 **4.057 秒**。重扫确实命中 4,075 个子树（230,353 项），较上一版快 **3.680 秒**，仍超 1 秒门槛 **0.579 秒**。只读预览 14.898 ms 即达；另计索引落盘等待，冷／重分别为 19.384／21.680 ms。

实测机器 Apple M5 Pro、macOS 27.3、Swift 6.4.2、普通权限；采用单轮顺序对照，非逐轮交错。Data 扫描的一秒堆栈采样中，活动读栈主要在 `getattrlistbulk`（427 样本）、`openat`（208）和 `fstatat`（70），另有等待队列及工作线程空闲；这不是调用次数或耗时分解。重扫仍须通过两次事件核验、逐目录验证实际访问权，并实时遍历不可复用项。

真实 FSEvents 临时目录验证中，五次包含归档回放、空文件见证及排空的成功操作为 **35.744–37.789 ms/次**（测试构建，非整卷基准）。实测出现了深层写入后立即重扫只复用未变分支，也出现过归档锚点未重放成功时退化全扫；两者结果均与实时全扫一致。另一次立即写入使之前的动作凭据失效。协议替身测试确定性验证连续历史下只重读受影响分支。

空间透镜首轮为 23–30.6 秒（粗轮询），重开后的首次扫描为 28.3–29.3 秒；系统缓存未清空，同进程重扫未测成。它显示已用 948–954 GB（共 995 GB），另列可清除约 15 GB。扫描路径口径对齐不代表可读权限或容量算法相同；不把拂尘目录分配量与该应用的已用容量混为一谈。

## 如何复现

基准只运行扫描器，不启动清晏、不清空 macOS 缓存、不操作系统废纸篓或用户目录。`cold` 没有应用索引；`warm` 由另一个进程读取同一索引，并报告 `prior_pid`、实际复用项数及完成时刻。`cached_first` 只表示上次预览回调，不计为实时扫描完成。用 `SWEEP_BENCH_WORKSPACE=1` 可另外测运行应用快照和可见所有者解析；不要把 `scan-only` 的耗时当作 SwiftUI 结果页已渲染的耗时。

```sh
bench=Scripts/bench/sweep-scan-benchmark.sh
root="$HOME/Library/Application Support/Autodesk"
out=$(sh "$bench" compile --reuse-index Sources/HalcyonPlatform/Sweep "$root" --startup-group --startup-volume)
trap 'sh "$bench" cleanup "$out"' EXIT
for scope in "$root" --startup-group --startup-volume; do
    sh "$bench" scan "$out" "$scope" cold
    sh "$bench" scan "$out" "$scope" warm
done
sh "$bench" fts "$out" "$root" default
sh "$bench" du "$out" "$root" allocated
sh "$bench" fts "$out" --startup-group default
sh "$bench" du "$out" --startup-group allocated
```

`compile` 在启动 Data 卷上的 `$TMPDIR` 创建 `0700` 私有目录，放索引、日志和编译缓存；用 `cleanup` 删除，不写外置卷。整卷时它在被测 Data 范围内，与产品索引同卷。索引等扫描测量结束才落盘，写入单列 `index_write_wait`；没有人为忽略其真实事件。主目录同时有其他工作树在构建，属于整卷重扫的真实变化和 I/O 噪声。静态 Autodesk 另作无变化对照。

`--startup-group` 验证密封系统快照与 Data 卷同组，分别遍历并合计，以 `f_fsid` 截断 firmlink 或其他卷的后代；边界入口可能仍计入项目数，但不重计内容。`--startup-volume` 只扫 Data，等同产品默认范围。裸 `fts` 单线程用 `FTS_PHYSICAL | FTS_XDEV`，整卷另查 `f_fsid`；`du -skx` 用 KiB 计量，换算为字节。若 System、Data 共用 `st_dev`，`du -x` 无法隔离 System，脚本只报告 Data，不给误导的合计。被拒访时 `du` 可能输出部分字节并返回非零，不能当作完整盘容量。

## 冷扫与增量边界

- 本地 APFS 用 `getattrlistbulk` 拉取名称及普通文件的可核对属性；压缩、稀疏、资源叉、硬链、特殊项及属性不全使用实时 `stat`。已核实内置 SSD 上可并行处理有界的兄弟子树，按原始次序合并。工作发现多硬链或超过深度预算便回到有序遍历，项目数算每个名称，用量仍按同卷 inode 去重。机械盘、网络卷或无法识别的介质不启用并行。仅对必要的展示层级保留节点与归属，清理凭据不从硬盘恢复。
- `~/Library/Application Support/com.serein.halcyon/SweepIndex/` 只保留一个最近范围：只读预览、卷和根身份、事件记录位置以及完整普通子树的路径、数量、用量。只读预览生成的行不可清理。索引文件 `0600`、目录 `0700`，原子替换；先验格式、长度、SHA-256 校验和与卷身份。校验和用于发现损坏，不是同账号文件的认证凭据。
- 事件历史要求同一卷 UUID 与 FSEvents 数据库 UUID、实际重放到已知归档记录、无丢失、回绕或影响该子树的事件。`HistoryDone` 只分隔历史与实时事件，不证明完整性。见证文件是同设备、内置启动 Data 卷上拂尘私有索引目录中的唯一空文件；只有实时看到它的创建事件，才把不晚于该事件 ID 的记录用于判断。每次事件操作至多等待 950 ms；任何不确定（包括见证创建、删除或重放失败）都回到实时遍历。成功或失败会立即尝试删除，后续扫描会清掉可确认的空残留。不为其他卷创建文件。
- 命中的分片仍重新检查真实目录的访问权、卷与保护状态；扫描结束再次收束已复用分片的事件区间。废纸篓核对本次事件凭据并实时生成清单，直接删除则在确认前实时重数、执行前复核确认清单。索引没有删除授权，见证之后的变化也不能跳过动作时核对。

## 分类边界

以下仅适用于物理用户目录 `.../Users/<用户>/Library`；启动卷 Data 别名归一化，同名的系统 `/Library` 不会获准清理。

| 目录 | 当前取舍与理由 |
|---|---|
| Application Support | 共享根不可整项处理；完整可读的应用目录（例如未使用时的 Autodesk）可单选，仅能移到系统废纸篓。TCC、云文件提供者、MobileSync、清晏签名材料/本地索引等仍只读。 |
| Caches、Logs | 可重建的缓存/日志不等于可以整根移除；仅按所有者处理，仍是废纸篓优先且禁止直接删除。 |
| Containers、Group Containers | 禁止整根处理；署名可辨的闲置应用目录可以移入废纸篓。运行包 ID、签名 group/team 匹配、无法确认的 UUID 容器继续保护；共享组签名信息不足时保守拒绝。 |
| Developer | 不以“开发产物”为由放开整个目录。Xcode、CoreSimulator 等按使用者保护；DerivedData 的可重建标记不延伸到 Archives 等不可重建内容，均不开放直接删除。 |
| Saved Application State | 只允许处理单个闲置应用的状态目录，按去掉 `.savedState` 后的应用身份归属；不触碰仍在运行的应用或整棵目录。 |
| 其他位置 | Keychains、Mail、Messages、云同步等敏感树、系统保护目录、只读卷、保护标记、未完整扫描、跨卷和包内路径原限制不变。分类根不可清理**不等于**所有后代都不可选；反之，选择祖先也不能绕过受保护子项。 |

`SweepScanEvent` 仍只有 `.progress` / `.finished`。界面读取 `progress.partialRoot`；`cachedAt != nil` 明示“上次扫描”，`currentPath` 是本次所查范围或分支，只有 `.finished` 才安装可清理候选。`node.isTrashOnly` 禁用混合选区的直接删除；`node.protectionReason == .runningApplication` 表示正在使用。`supportsScanIndex` 为真时可调用 `try await service.clearScanIndex()`；不支持的实现默认隐藏入口。
