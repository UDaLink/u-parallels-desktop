# 0004 客户机集成：全 virtio 通道与 U Tools

- 状态：已接受
- 日期：2026-12-14
- 相关决策：Q4

## 背景

VZ 只向客人暴露 virtio 设备，而 Windows 不自带任何 virtio 驱动。共享文件夹、剪贴板、分辨率、声音都需要客人侧配合；剪贴板没有任何 VZ 公开 API。

可选通道有三条：virtio 原生（virtio-fs + vsock）、TCP over NAT、RDP。

## 决策

- 磁盘、网卡、显示、声音全部使用 virtio-win 驱动。
- 共享文件夹使用 VZ 的 virtio-fs，客人侧用 WinFsp + `virtiofs.exe` 挂载为盘符。
- 剪贴板、心跳、时间同步、控制指令由自研 `U Tools` 代理走 **virtio-vsock**。
- U Tools 与驱动、WinFsp 一起打进一个安装包，由安装应答文件在首次登录时静默安装。

## 备选

- 代理走 TCP：少一个 vsock 驱动，但桥接/网络变化后主机地址会漂，稳定性差一档；作为 viosock 不稳定时的备选。
- 共享文件夹走 SMB：需要主机常驻文件服务，权限模型复杂，性能一般。
- RDP：剪贴板与共享盘白送，但本质是远程桌面，输入延迟与"本机感"不符合目标。

## 后果

- Windows 首次安装必须能加载 virtio 存储驱动，这由 `answer.iso` 保证。
- 共享目录关闭时，文件剪贴板退化为仅文本。
- viosock 在 ARM64 上的稳定性需要在 M2/M3 验证；若失败，只替换传输层，消息协议不变。
