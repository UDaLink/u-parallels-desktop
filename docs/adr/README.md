# 架构决策记录

每篇记录一个已经做出的架构决定：背景、决策、备选与后果。改架构先改 ADR，再改代码。

| 编号 | 标题 | 状态 |
|---|---|---|
| [0001](0001-virtualization-backend.md) | 虚拟化后端：VZ 单后端 + 协议抽象 | 已接受 |
| [0002](0002-product-shape.md) | 产品形态：GUI + 菜单栏 + CLI | 已接受 |
| [0003](0003-bundle-and-disk-format.md) | 虚拟机包与磁盘格式：.upvm + ASIF | 已接受 |
| [0004](0004-guest-integration.md) | 客户机集成：全 virtio 通道与 U Tools | 已接受 |
| [0005](0005-networking.md) | 网络：仅 NAT + 端口映射 | 已接受 |
| [0006](0006-unattended-install.md) | 安装：自动应答文件，不改原版 ISO | 已接受 |
| [0007](0007-guest-stack.md) | 客人技术栈：C# / .NET 10 | 已接受 |
| [0008](0008-process-model.md) | 进程模型：谁启动谁持有 | 已接受 |
| [0009](0009-dependency-policy.md) | 依赖策略：宿主零运行时第三方依赖 | 已接受 |
| [0010](0010-naming-and-identifiers.md) | 命名与标识符 | 已接受 |
| [0011](0011-license-and-collaboration.md) | 许可证与协作规范 | 已接受 |
| [0012](0012-build-and-signing.md) | 构建与签名：ad-hoc 本地构建 | 已接受 |
| [0013](0013-windows-guest-feasibility.md) | Windows 客人可行性：VZ 路线失败 | 已接受 |
| [0014](0014-windows-engine-qemu-hvf.md) | Windows 引擎：QEMU + Hypervisor.framework | 已接受 |
| [0015](0015-guest-tools-split.md) | U Tools 拆成 Service 与 Agent | 已接受 |
| [0016](0016-shared-drive-winfsp.md) | `U:` 共享盘用 WinFsp | 已接受 |
| [0017](0017-tcp-channel-and-netkvm.md) | 宿客通道改用 TCP，客人补 netkvm | 已接受 |
| [0018](0018-drive-in-agent-and-tcp-agent-link.md) | `U:` 由 Agent 挂载；Service↔Agent 回环 TCP | 已接受 |
| [0019](0019-install-performance-nvme-media.md) | 安装性能：NVMe 安装源盘替代光驱 | 已接受 |

新增 ADR 时复制现有文件的四段结构，编号递增，并把本表补一行。
