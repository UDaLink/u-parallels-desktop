# 0019 安装性能：NVMe 安装源盘替代光驱

- 状态：已接受
- 日期：2026-12-17
- 相关决策：安装性能（Q1–Q4，2026-12-17 确认）
- 修订：[0009](0009-dependency-policy.md) 的宿主依赖、[0014](0014-windows-engine-qemu-hvf.md) 的启动项与安装介质

## 背景

M2 的安装流程里，Windows Setup 从 USB 光驱（usb-storage，BOT 协议）读 `install.wim`，一次 75 分钟的安装里有约 64 分钟花在应用镜像上：

- 光驱每收到一条 SCSI 命令有约 5.6 ms 固定开销，读 `install.wim` 只有约 4 MB/s；同一时刻 QEMU 的 vCPU 全部在 WFI，CPU 几乎空闲，瓶颈是纯 I/O。
- 同一台宿主上 virtio-blk（writeback）顺序写 2664 MB/s；把 `install.wim` 拷到本地盘再应用，只要约 3 分 20 秒。
- compact 不是主因：关闭 compact 对照后差距仍在光驱读取。

目标：8 核 / 8 GB / 64 GB 的虚拟机从点「启动」到自动装完、登录桌面、U Tools 装好 **≤ 15 分钟**（2026-12-17 确认：允许改安装介质提供方式与宿主一次性预处理缓存，预处理耗时另报、不计入 15 分钟，安装仍必须由 Windows 官方安装程序完成）。

## 决定

1. **NVMe 安装源盘**：宿主在创建虚拟机前一次性生成 `install-media.raw`——12 GiB 稀疏 raw、GPT 单分区、FAT32（卷标 `WSWIN`），内容是 ISO 根（去掉 `sources/install.wim`）加上 `wimlib-imagex split` 拆出的 `install.swm` / `install2.swm` 分卷（每卷 3800 MiB，低于 FAT32 的 4 GiB 单文件上限）。Windows Setup 在卷被正确识别后会自行发现 `install.swm`。
2. **缓存**：安装源盘缓存在 `~/Library/Application Support/U Parallels Desktop/install-media/<ISO 路径 SHA-256 前 16 位>/`，`meta.json` 记录 ISO 大小与修改时间；同一 ISO 的所有虚拟机复用，ISO 变化自动重建。缓存只存盘不存源码目录，删除后下次创建重建。实测一次性生成约 46 秒。
3. **安装期设备**：`-drive file=<install-media.raw>,if=none,id=src0,format=raw,readonly=on` + `-device nvme,drive=src0,serial=UPDSRC01,addr=0x5`（固定 PCI 地址 0x5）。安装期不再挂原版 ISO 光驱，只保留 `answer.iso` 与 U Tools 光盘；原版 ISO 只在生成缓存时读取。
4. **启动项**：NVRAM 模板 `Sources/UPCore/Resources/qemu/edk2-aarch64-vars.fd.gz` 预置第一启动项 "Windows Setup"：
   `PciRoot(0x0)/Pci(0x5,0x0)/NVMe(0x1,00-00-00-00-00-00-00-00)/HD(1,GPT,22AAF656-EA50-4746-95F0-C54EA20ABA71,0x800,0x17FF000)/\EFI\BOOT\BOOTAA64.EFI`，
   删掉原来的光驱启动项。分区唯一 GUID、起始 LBA 2048 与扇区数 0x17FF000 是写死的契约，定义在 `InstallMediaCache` 常量里，改一边必须同步另一边。Windows 安装程序应用完镜像后自己重启、把 "Windows Boot Manager" 排到第一，不会再回到安装程序（原型 #1 的 NVRAM 转储可证）。
5. **DiskID**：带 NVMe 源盘时 Windows 里 NVMe 是磁盘 0、virtio-blk 目标盘是磁盘 1（ISO 与 NVMe 两种启动路径都如此），应答文件 `DiskConfiguration` 与 `InstallTo` 的 `DiskID` 均为 1。
6. **安装完成判定**：首次登录时 `FirstLogonCommands` 装好 U Tools，Agent 连回控制通道即视为安装完成，`config.json` 的 `install.completed` 置 `true`；此后启动不再挂安装源盘、应答光盘与 U Tools 光盘，只从 NVRAM 里的 Windows Boot Manager 启动。
7. **依赖**：生成安装源盘调用 Homebrew 的 `wimlib`（拆分 WIM）与 `mtools`（免挂载写入 FAT32），以及系统自带的 `hdiutil`、`newfs_msdos`。缺失时向导与 CLI 直接提示 `brew install wimlib mtools`。

## 备选

- **只调光驱参数（缓存策略、队列深度）**：瓶颈是 USB BOT 每条命令的固定开销，不是带宽，调不动。
- **`bootindex=1` 指向 NVMe**：确实不用任何按键就能进 WinPE，但 QEMU 的启动项优先级高于 Windows Boot Manager，应用完镜像重启后又进安装程序，17%→100% 无限重装。
- **无启动项、落进 UEFI Shell 再手动 `fs1:\efi\boot\bootaa64.efi`**：能装通，但每台虚拟机要敲命令，无法自动化。
- **exFAT / NTFS 分区避开 4 GiB 限制**：EDK2 固件没有对应驱动，读不到 `\EFI\BOOT\BOOTAA64.EFI`。
- **把 wimlib / mtools 打包进应用，或纯 Swift 自研 WIM 拆分**：前者有 GPL 合规与体积成本，后者工作量大、格式细节多，均否决。

## 后果

- 2026-12-17 实测（M5，8 核 / 8 GB / 64 GB，CLI 创建 + 与 `QEMUCommand` 相同的参数启动）：开始安装到镜像应用完成 1 分 44 秒（原约 64 分钟）；QEMU 启动到桌面 5 分 42 秒，到首次登录脚本结束、`UToolsService` 运行 6 分 19 秒，远低于 15 分钟目标。
- 安装源盘缓存占 12 GiB 稀疏空间（实际约 8.3 GB）；删除安全。
- 宿主要装 `wimlib` 与 `mtools`；它们只影响创建/重建缓存，已装好的虚拟机启动不依赖它们，也不依赖 ISO 是否还在。
- 换 ISO 后缓存自动失效重建；`InstallMediaCache` 的固定 GUID / 尺寸与 NVRAM 模板是一对，改错启动项失效、固件落进 UEFI Shell。
- `QEMUBackend` 不再发送 "按任意键从光盘启动" 的空格键序列。