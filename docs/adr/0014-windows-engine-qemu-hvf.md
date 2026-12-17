# 0014 Windows 引擎：QEMU + Hypervisor.framework

- 状态：已接受
- 日期：2026-12-14
- 取代：0001 中"Windows 使用 VZ"的部分
- 相关决策：Q1（后端）、Q6（安装方式）、Q17（音频暂缓）

## 背景

ADR-0013 的实测表明 stock VZ 无法稳定引导 Windows 11 ARM64。维护者选择 QEMU，同时要求性能、扩展性、交互与稳定性。

## 决定

1. **CPU 与内存**：`-machine virt,accel=hvf,highmem=on -cpu host`，客人直接跑在 Apple hypervisor 上。
2. **固件**：EDK2 aarch64 code + 每虚拟机 64 MB NVRAM。NVRAM 模板预置第一启动项 "Windows Setup"，指向 NVMe 安装源盘上的 `\EFI\BOOT\BOOTAA64.EFI`（2026-12-17 修订，见 [0019](0019-install-performance-nvme-media.md)；原方案是用 `bcfg` 写光驱启动项）。
3. **磁盘与安装**：virtio-blk + 稀疏 `disk.raw`；原版 Windows ISO 预处理成 12 GiB 的 NVMe 安装源盘（`install.swm` 分卷），安装期与自动生成的 `answer.iso`、U Tools 光盘一起挂载（2026-12-17 修订，见 [0019](0019-install-performance-nvme-media.md)）。安装靠 autounattend 绕过 TPM 检查，不提供虚拟 TPM。
4. **显示**：安装期用 `ramfb`；U Tools 安装 viogpudo 后写 `runtime/gpu-ready`，后续启动改用 `virtio-gpu-pci`，当前验证分辨率 1280×800。
5. **画面与输入**：QEMU 只开 VNC（Unix socket），应用内嵌自研 RFB 3.8 客户端渲染。键盘按物理键码映射为 keysym，窗口级事件监视器保证 SwiftUI 不会吞掉按键；Command 快捷键保留给宿主。
6. **网络**：仅 QEMU user-mode NAT，不做桥接。
7. **音频**：v1 暂不接入；设备图保留扩展位置。

## 后果

- 宿主需要 QEMU 与 EDK2；分发时必须把 QEMU 放进应用包或明确安装步骤，ADR-0009 待修订。
- VNC 是当前唯一画面通道，动态分辨率尚未协商；改变客人分辨率后需要重连画面。
- 没有 TPM，Windows 可能提示"不满足系统要求"，依赖 TPM 的功能受限。
