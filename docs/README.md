# 文档索引

清晏 · Halcyon 的产品、架构、开发与发布文档入口。仓库目录与 target 的规范以[仓库结构与工程约定](architecture/REPOSITORY.md)为准；可视化导图见 [XMind 仓库逻辑导图](https://app.xmind.com/share/JOI1sE8Q)。

## 产品与界面

- [产品说明](product/PRODUCT.md)：现有能力、待实现功能与路线图。
- [设计系统](product/DESIGN.md)：信息架构、视觉令牌、图表与界面验收规范。

## 架构

- [运行时架构](architecture/ARCHITECTURE.md)：target 职责、数据流与常用源码入口。
- [仓库结构与工程约定](architecture/REPOSITORY.md)：目录布局、分层依赖、命名、不可变标识与工程门禁。
- 架构决策记录：
  - [0001 · Swift Package 分层与依赖方向](architecture/decisions/0001-swift-package-layering.md)
  - [0002 · 直接分发](architecture/decisions/0002-direct-distribution.md)
  - [0003 · 特权助手边界](architecture/decisions/0003-privileged-helper-boundary.md)
  - [0004 · 标识改名](architecture/decisions/0004-identity-rename.md)

## 开发与发布

- [原生菜单与窗口核对表](development/APP-BEHAVIOR-CHECKLIST.md)：常用快捷键及实机复核步骤。
- [扩展制作指南](development/EXTENSIONS.md)：扩展清单、运行协议、读数格式、调试与安全边界。
- [历史遗留清单](development/LEGACY-INVENTORY.md)：已清理项、需协调项与必须保留的兼容标识。
- [采样性能记录](development/SAMPLING-PERFORMANCE.md)：SMC 只读采样与关闭主窗口后的界面开销测量。
- [构建与发布](release/RELEASING.md)：本地构建、签名、公证、Sparkle、版本号与发布流程。

硬件安全边界以仓库根目录的 [SECURITY.md](../SECURITY.md) 为准。