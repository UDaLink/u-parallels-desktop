# 0013 Windows 客人在 Virtualization.framework 上的可行性

- 状态：已接受 A（Windows 改用 QEMU + Hypervisor.framework）
- 日期：2026-12-14
- 相关决策：Q1（后端）、Q2（验收线）、Q6（安装方式）、Q17（音频）

## 背景

M1 要在 stock Virtualization.framework（VZ）上把原版 Windows 11 ARM64 ISO 启动到安装界面。实机验证推翻了 ADR-0001 中"VZ 可以运行 Windows"的乐观假设，需要重新选择 Windows 的执行底座。

验证环境：MacBook Air M5 / 24 GB / macOS 27.0.1，Windows 11 Client ARM64 26300 中文 ISO，VZ 设备图为 EFI + virtio 磁盘 + 两个 USB 光驱 + virtio 显卡/NAT/声卡/vsock。

## 实测结论

1. **原样启动时 Windows 永远停在引导阶段**：虚拟机仅 1 个 vCPU 满载 100%，画面全黑，磁盘无写入。
2. **私有开关能让引导继续**：对 `VZGenericPlatformConfiguration` 调用私有方法 `_setPerformanceMonitoringUnitEmulationEnabled(true)` 后，CPU 占用下降，但虚拟机在数秒后以"内部虚拟化错误。虚拟机意外停止。"终止。这与社区在 macOS 27 上的结论一致：Apple 固件不向客人提供线性帧缓冲，Windows Boot Manager 写显存时被 hypervisor 杀掉。
3. **Windows 安装程序本身也不适配**：
   - Setup 的兼容性扫描把 TPM 视为硬性要求；
   - 绕过 TPM 后，`DiskLayoutMakeSystem` 以 `0x8007000e` 失败；
   - WinPE 没有 Apple 虚拟显卡的驱动，安装界面无法渲染。
4. **同一套 VZ 设备图可以正常启动 Alpine Linux ARM64**：说明磁盘、ISO、显示、输入链路本身没有问题，故障是 Windows 特有的。

社区方案（tart 的 Windows 预览分支）用三件事绕过：私有 PMU 开关、自研约 7 KB 的 UEFI 帧缓冲驱动、以及跳过 Setup 的 WinPE 脚本（diskpart + DISM）。代价是私有 API 随 macOS 更新失效、没有交互式安装界面、维护成本高。

参考：<https://mustafaakin.dev/blog/windows-on-tart/>

## 选项

### A. Windows 改用 QEMU + Hypervisor.framework（推荐）

- Windows 走 QEMU，VZ 保留为第二后端，服务 Linux/macOS 客人。
- 安装界面、TPM（swtpm）、UEFI 帧缓冲、virtio 驱动都是成熟路径。
- 代价：引入 QEMU 与固件依赖，包体增大，ADR-0009 的"宿主零第三方依赖"需要修订；CPU 仍走 Apple hypervisor，单核性能接近原生，磁盘与图形路径需重新测量。

### B. 继续 VZ，复刻 tart 方案

- 启用私有 PMU API，自带 UEFI 帧缓冲驱动，用 WinPE 脚本完成分区与镜像展开。
- 没有交互式安装界面，用户不能选择版本/分区；私有 API 可能在任意 macOS 更新后失效，与"稳定性极高"的目标冲突。

### C. VZ 只支持 Linux/macOS，Windows 暂缓

- 先交付稳定可用的 Linux/macOS 虚拟机，Windows 标记为暂不支持。
- 与项目"个人专用 Windows 虚拟机"的核心目标偏离。

## 建议

选 A：Windows 是产品的主场景，必须走能完整安装、能长期维护的路径；VZ 的单后端约束让位于可用性。若维护者更看重"零外部依赖 + 原生 VZ"，则只能选 B，并接受私有 API 与脚本化安装的限制。

## 决定

2026-12-14，维护者选择 A。Windows 引擎改为 QEMU + Hypervisor.framework；VZ 后端保留在树内，但不再承担 Windows 客人。落地细节、UEFI 启动项、显卡与输入链路见 [0014](0014-windows-engine-qemu-hvf.md)。

## 后果

- 仓库引入 QEMU、EDK2 固件与 virtio-win 驱动作为构建/运行依赖，ADR-0009 的"宿主零运行时第三方依赖"需要按新引擎修订。
- 私有 PMU API 与脚本化 WinPE 安装不进入正式实现。
