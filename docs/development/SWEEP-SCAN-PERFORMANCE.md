# 拂尘扫描：可复现的本机对照

**冷扫**指没有拂尘索引的首轮，**热扫**指同进程、同一目录紧接的第二轮。没有清空 macOS 的文件系统缓存。此处区分“看到上次结果”和“本次实时扫描结束”：前者不授予清理权限，也不是已扫描进度。

## 结果

**同一 Autodesk 目录，235,070 项：首次扫描从 8.034 秒降到 5.535 秒，同进程重扫从 7.689 秒降到 6.970 秒；带时间的上次结果先到，扫描器回调为 2.879 ms。** 这是实测，不是冷盘保证。本次未能核实 CleanMyMac 的同目录完成时间，不能说已经快过「空间透镜」。

| 工作集 | 原版冷 / 热（秒） | 新版冷 / 热（秒） | 新版首条实时 / 上次预览（ms） | 裸 `fts` NOSTAT / 默认（秒） | `du -skx`（秒） |
|---|---:|---:|---:|---:|---:|
| `Application Support/Autodesk` | 8.034 / 7.689 | 5.535 / 6.970 | 12.494 / 2.879 | 4.273 / 1.748 | 7.04 |
| 其中 `webdeploy/production/b43a…a21d`，109,509 项 | 5.080 / 2.947 | 0.709 / 0.546 | 3.228 / 0.632 | 0.764 / 0.857 | 0.67 |

两版在上述工作集分别得到相同的「分配 / 逻辑」字节数：`26,964,041,728 / 26,307,039,026` 和 `12,314,034,176 / 12,008,774,267`。两次均完整覆盖，无拒访、不可读或跳卷。`du` 的 26,332,072 / 12,025,424 KiB 也分别与分配量一致。裸遍历不做分类、哈希、候选验证和进度显示；新版仍没有在大目录上普遍快过裸遍历。

限制：两组时间**没有逐轮交错**，父目录还会预热子目录。最终版之后再跑同一旧二进制，大目录旧版为 8.792 / 8.438 秒；不同次的裸 FTS 耗时也有波动。新版大目录的热扫本轮慢于其自身冷扫，不能承诺每次热扫都更快。另用 `SWEEP_BENCH_WORKSPACE=1` 追加一次真实运行包快照和 Launch Services 可见所有者解析（不启动 GUI）：大目录首条上次预览 39.386 ms、本次完成 4.645 秒；子目录分别为 43.741 ms、1.418 秒。这是后台回调时刻，不是屏幕显示时刻；此附加轮位于 FTS 之后，不参与上表首次/重扫的对比。

**CleanMyMac 对照未取得。** 本机已装 5.7.4，已在「空间透镜」打开选取文件夹。文件选择器可见主目录里同名的 `Autodesk`，但没有确认它是 `~/Library/Application Support/Autodesk`，所以未发起扫描，也未操作清理、授权或购买。没有用另一棵树的耗时伪作对照。

## 如何复现

基线为 `f12caed5e07988215de17862d040a6b3ba71542c`，Apple M5 Pro、arm64、macOS 27.3、本地 APFS、Swift 6.4.2。使用相同 Swift 基准入口、`swiftc -O -whole-module-optimization` 和普通用户权限，不启动清晏、不写被测目录，不测 Trash 或删除。

```sh
baseline=f12caed5e07988215de17862d040a6b3ba71542c
mkdir -p .build/sweep-bench/base
git archive "$baseline" Sources/HalcyonPlatform/Sweep | tar -xf - --strip-components=3 -C .build/sweep-bench/base
root="$HOME/Library/Application Support/Autodesk"
child="$root/webdeploy/production/b43a07003c01dd54425db484d23b1c5e6248a21d"
sh Scripts/bench/sweep-scan-benchmark.sh .build/sweep-bench/base "$root" "$child"
sh Scripts/bench/sweep-scan-benchmark.sh --index Sources/HalcyonPlatform/Sweep "$root" "$child"
/usr/bin/time -p /usr/bin/du -skx "$root"
```

机器上没有该软件或该版本时，换成自己的稳定目录，把**同一绝对路径**传给两版。脚本拒绝扫描包含其自身输出的目录。每版每个工作集自行连续运行两轮，再运行两种裸 BSD `fts`：`FTS_PHYSICAL | FTS_XDEV`，分别附加 `FTS_NOSTAT` 和默认属性。计时使用单调钟；不把编译、启动、输出等时间计入扫描。没有测启动卷、整个主目录或整个 `~/Library`，避免交互应用、权限提示和持续变化的工作集干扰。

## 时间花在哪里

对单独启动的**基线**进程使用 `/usr/bin/sample <pid> 1 2`。扫描线程实际记录 365 个样本，栈顶 `fstatat` 190（52%）、`__getdirentries64` 86（24%）、`__openat` 36（10%）；另一个线程的等待样本未混入分母。这是一秒的时间采样，不是每项系统调用次数或整棵树的精确阶段计时。Autodesk 基线首轮回调 79 次，而不是每个文件更新一次界面；末次进度到返回约 2.5 ms，包括构建可见树及候选表。基准不启动 SwiftUI，不含视图排版、主线程拥堵或 Launch Services 的可见应用名称解析时间。

在宽目录上，仅并发读属性：本地 APFS 最多四路 `fstatat`，每个目录窗口最多 64 项；消费顺序仍按原始名单，因而硬链接归属、目录摘要和可选项不会因任务先后不同而漂移。预取的目录仍要实际打开并核验身份，网络卷与清理预检不使用这条快径。取消不再发出结果，也不提交索引；已经进入内核的有界读取不能强制抢占。

冷扫把安全路径判定下推到共用祖先，仅在结构边界重新解析完整路径；普通文件不再为安全检查构造完整路径。包类型只在展示时判断，同一扩展名在一次遍历内复用。子目录用同一个已打开、已核对身份的描述符枚举，避免再打开 `.`；不跟随软链。部分结果包含已扫的大小、项目数、已完成的一级行以及当前正在测量的分支。每约 120 ms 最多发一条进度；没有总项目数时不猜百分比。读取错误保留原因和下限；硬链接仍按同卷 inode 去重，分配量与逻辑量分别计算。

## 热扫为什么不直接信磁盘索引

- 只在 `~/Library/Application Support/com.serein.halcyon/SweepIndex/` 保存**一个最近范围**的只读展示预览、时间与卷/根身份。不保存文件内容、清理候选、凭据或可重放的删除摘要。目录权限 `0700`、文件 `0600`，按组分量无跟随打开、校验长度/版本/校验和后才解码，原子替换。最多 8 MiB；宽树的预览合并较小子项，最终结果不截成这棵预览。
- 仅进程内缓存**真正枚举到 EOF**、前后身份一致的目录项原始名字。对于同一已验证本地 APFS 卷，目录身份、时间、属性和系统 `ATTR_DIR_ENTRYCOUNT` 一致才复用。变过的目录重读；每个叶子的实时 `fstatat`、容量、权限、目录身份前后核对、跨卷判断和硬链接去重仍执行。不会因为父目录 mtime 没变而漏掉原地扩大的文件。名单在本次真实复核时生成新的授权，不从磁盘恢复。内存预算 16 MiB、单目录最多 16,384 名称；超限仍正常实时枚举。
- 跨启动保留即时展示，不保留受信任的目录名单。校验失败、索引缺失、卷 UUID 或根身份改变时回到完整枚举；非本地卷不复用该索引。清除只处理自有索引文件，旧的在途扫描不能把它重新写回；不影响用户原目录或废纸篓。
- 不用 Spotlight 当容量真值：排除项和未建立索引的目录都会缺失，搜索元数据也不等于 `st_blocks`。没有把 FSEvents 的“没看到事件”当作子树未变：历史可能中断、合并、丢弃，跨链接修改和访问权变化也得校正。当前是**增量目录枚举 + 实时属性复核**，不是跳过整棵未变化子树的 FSEvents 增量扫描。没有为了提速改动卷的索引设置。
- 本机对 Autodesk、其 `webdeploy`、`~/Library`、`~/Library/Caches` 实读 `ATTR_CMNEXT_RECURSIVE_GENCOUNT` 均为 0；按 `getattrlist(2)`，未标记 maintain-dir-stats 的目录没有可依赖的递归代数。没有用目录 mtime 代替这个不存在的保证，也没有把 `ATTR_CMN_GEN_COUNT` 当作 `stat.st_gen` 填入删除凭据。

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
