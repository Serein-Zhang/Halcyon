# 第三方声明

清晏本身以根目录 [MIT 许可证](LICENSE) 发布。第三方组件仍按各自许可证提供，不受清晏许可证替代。

## 随应用分发的组件

`Package.resolved` 将唯一的外部 SwiftPM 依赖固定为 Sparkle 2.10.1（revision `ab7d71291238df6e0492143b120c9b696a35f603`）。发布应用在 `Contents/Frameworks` 中包含 Sparkle，并在 `Contents/Resources/Sparkle-LICENSE.txt` 中附带上游完整许可证与声明文本。

| 组件 | 版本 | 来源 | 许可证 |
|---|---|---|---|
| Sparkle | 2.10.1 | [sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle/tree/2.10.1) | MIT；上游 `LICENSE` 同时载有下列随附组件的声明 |
| bsdiff（`bsdiff.c`、`bspatch.c`） | 4.3 | [bsdiff](https://www.daemonology.net/bsdiff/)；随 Sparkle 2.10.1 分发 | BSD 2-Clause |
| sais-lite（`sais.c`、`sais.h`） | 2010-08-07 | [上游项目](https://sites.google.com/site/yuta256/sais)；随 Sparkle 2.10.1 分发 | MIT |
| Portable C implementation of Ed25519 | 上游未标注独立版本；随 Sparkle 2.10.1 分发 | [orlp/ed25519](https://github.com/orlp/ed25519) | zlib License（上游随附的许可文本） |
| `SUSignatureVerifier.m` | 上游未标注独立版本；随 Sparkle 2.10.1 分发 | [Sparkle 2.10.1 源码](https://github.com/sparkle-project/Sparkle/tree/2.10.1) | BSD 2-Clause |

上述许可证均为允许再分发的宽松许可证，与本项目采用 MIT 许可证兼容。打包时需保留 Sparkle 的 `Sparkle-LICENSE.txt`；仓库中的本文件提供组件、版本、来源和许可证索引。

## 仅作事实或格式参考、未复制代码

下列来源在项目文档或源码注释中仅用于协议、ABI、公开硬件观察或文件格式事实；项目记录说明未复制其实现代码，因此它们不是随应用分发的第三方代码依赖。

| 来源 | 版本或固定定位 | 记录的许可证 |
|---|---|---|
| fand SMC protocol notes | commit `d4bbcc808103d6593740169de9c23e3041569a14` | MIT |
| OpenCorePkg | 1.0.7 | BSD-3-Clause |
| exelban/stats | commit `fc3033afe6ea9e746048c7d903c325db78772136` | MIT |
| fanpro | commit `c312596f8ab086bb8aadd7640b7a945911e61e1c` | MIT |
| Onyx | commit `102c87083534ec3c7bc45908c3fab5bb98f28de9` | 未记录；仅引用公开的只读硬件观察，不含其代码 |
| AutoFansMac | commit `d4d2ae6232e0837f577ed80b915ac230b9d16d65` | MIT |
| fan-control | commit `a34c450065fea6ba7a60cf4988637ff89cc99a1a` | MIT |
| WebKit | commit `2f7f2a11688698603f8ef12421efd6e3ace72685` | BSD-2-Clause |
| Chromium | commit `468b344c2ad69f895134a3a97eddc40055812ca0` | BSD-3-Clause |
| Apple IOHIDFamily | `IOHIDFamily-421.6`, commit `ddfabab9d5907baaa51b66007a18853a08f66f62` | APSL-2.0 |
| `ds_store`、`mac_alias` | 1.3.4、2.2.4 | MIT |
| Mac-Finder-DSStore / `DSStoreFormat` | 1.00 | Perl 5 license |

以上来源不作为本仓库或应用包中的代码/素材分发。`Onyx` 的参考记录未注明许可证；因仅引用事实且没有复制代码，不影响随应用分发组件的许可核对。