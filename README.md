# U Parallels Desktop

在 Apple Silicon Mac 上运行 Windows 11 ARM64 的虚拟机应用。Windows 走 QEMU + Hypervisor.framework，目标是把"性能、稳定性、交互体验"做到个人每天愿意用的程度。

> 状态：**M2（日常可用）**。可以创建虚拟机、自动安装 Windows 11 ARM64、启动到桌面；共享目录显示为 `U:` 盘、文本剪贴板双向同步已真机打通，U Tools 随安装介质在首次登录时静默安装。分辨率自适应、声音、暂停恢复与性能验收在后续里程碑。

## 计划中的 v1 能力

- 用原版 Windows 11 ARM64 ISO 安装，自动应答文件完成分区、驱动加载与检查绕过
- virtio 磁盘 / 网络 / 显示 / 声音，接近原生的 CPU 与 I/O 性能
- 共享文件夹、双向剪贴板（文本与文件）、分辨率随窗口自适应
- 暂停与恢复、ISO 挂载与弹出、虚拟机库管理（重命名、克隆、删除）
- 菜单栏常驻控制，`upd` 命令行创建与启停
- NAT 联网与主机端口映射

快照、无人值守之外的系统定制、USB 直通、桥接网络不在 v1 范围，见 [路线图](docs/roadmap.md)。

## 系统要求

- Apple Silicon（M1 及以上），macOS 26 或更高
- 构建：Xcode 27、Swift 6.4、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（仅重新生成工程时需要）
- 运行时：`qemu-system-aarch64` 与 EDK2 aarch64 固件（`brew install qemu`）；首次创建虚拟机要生成 NVMe 安装源盘，需要 `wimlib` 与 `mtools`（`brew install wimlib mtools`）
- 客人系统：Windows 11 ARM64 安装镜像（自备许可证）
- 可选：.NET 10 SDK（构建 U Tools 时需要）

## 快速开始

```bash
make project     # 由 project.yml 生成 Xcode 工程（首次或改动工程配置后）
make app         # 构建 build/app/U Parallels Desktop.app（ad-hoc 签名）
make cli         # 构建 build/bin/upd
make test        # 单元测试
make ci          # 构建 + 测试 + 格式检查 + 应用构建
```

启动应用：

```bash
open "build/app/U Parallels Desktop.app"
build/bin/upd --version
build/bin/upd list
```

更完整的构建、签名与排错说明见 [docs/build.md](docs/build.md)。

## 仓库结构

```
Apps/UParallelsDesktop/   SwiftUI 应用外壳与工程配置
Sources/UPCore/           引擎：配置、包、状态机、QEMU 后端、TCP 通道与共享盘服务
Sources/UPUI/             可复用界面组件
Sources/upd/              命令行
Guest/UTools/             Windows 端 U Tools（C#）：Service、Agent、协议、WinFsp 卷、安装器
Tests/UPCoreTests/        单元测试
docs/                     架构、验收、限制、构建、路线图与 ADR
scripts/                  构建与校验脚本
```

## 文档

- [架构](docs/architecture.md)
- [协议](docs/protocol.md)
- [验收标准](docs/acceptance.md)
- [已知限制](docs/limitations.md)
- [构建与签名](docs/build.md)
- [路线图](docs/roadmap.md)
- [参考资料](docs/references.md)
- [架构决策记录](docs/adr/)

## 参与

提交规范、代码风格与 PR 检查项见 [CONTRIBUTING.md](CONTRIBUTING.md)。安全问题请按 [SECURITY.md](SECURITY.md) 私下报告。

## 许可证

[Apache-2.0](LICENSE)。随 U Tools 分发的第三方组件（virtio-win、WinFsp、.NET 运行时）许可见 [NOTICE](NOTICE)。

U Parallels Desktop 与 Parallels International GmbH 无关，"Parallels" 仅用于描述产品定位。
