# 构建与签名

## 1. 环境

| 组件 | 版本 | 用途 |
|---|---|---|
| macOS | 26+ | 运行与构建 |
| Xcode | 27 | Swift 6.4、macOS SDK |
| Swift | 6.4 | 命令行构建 |
| XcodeGen | 2.4+ | 由 `project.yml` 生成工程 |
| QEMU | 11.x | `qemu-system-aarch64` 与 EDK2 aarch64 固件 |
| wimlib | 1.14+ | 拆分 `install.wim` 为 `install.swm`（生成安装源盘，仅创建时用） |
| mtools | 4.x | 免挂载写入 FAT32 安装源盘（仅创建时用） |
| .NET SDK | 10 | 构建 U Tools（可选） |

安装 XcodeGen 与 QEMU：

```bash
brew install xcodegen qemu wimlib mtools
```

## 2. 构建宿主

```bash
git clone <仓库地址> u-parallels-desktop
cd u-parallels-desktop

make project    # 生成 Apps/UParallelsDesktop/UParallelsDesktop.xcodeproj
make build      # 编译 Swift Package
make test       # 单元测试
make app        # 产出 build/app/U Parallels Desktop.app
make cli        # 产出 build/bin/upd
```

`make app` 使用 `xcodebuild`，配置为 `Release`，产物落在 `build/app/`，不会污染源码目录。

启动：

```bash
open "build/app/U Parallels Desktop.app"
```

## 3. 签名

v1 使用 **ad-hoc 签名**，由 `Apps/UParallelsDesktop/Config/Signing.xcconfig` 控制：

```
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = -
DEVELOPMENT_TEAM =
```

Windows 走 QEMU 子进程，应用本身不再需要 `com.apple.security.virtualization` 权限；Hypervisor.framework 的使用者是 QEMU。检查签名：

```bash
codesign -dv --entitlements :- "build/app/U Parallels Desktop.app"
```

应看到 `Signature=adhoc`。

要换成 Developer ID（需要付费账号），不要修改受版本控制的文件，创建 `Config/Signing.local.xcconfig` 并在本地覆盖：

```
DEVELOPMENT_TEAM = YOURTEAMID
CODE_SIGN_IDENTITY = Developer ID Application
```

该文件已被 `.gitignore` 忽略。

## 4. 客人组件与安装介质

U Tools 是四个 .NET 工程：`UTools.Protocol`（帧与消息）、`UTools.Volume`（WinFsp 卷）、`UTools.Service`（SYSTEM 服务）、`UTools.Agent`（每用户托盘与 `U:`）。

```bash
dotnet build Guest/UTools/UTools.slnx -c Release
./scripts/build-tools-payload.sh   # 只产 payload 到 build/utools-payload/
./scripts/build-tools-iso.sh       # 产 build/utools.iso（含 payload、WinFsp、virtio 驱动）
```

`build-tools-iso.sh` 依赖 `build/components/` 下的 `winfsp.msi`、`virtio-win-*.iso` 与 EDK2 固件；缺失时会提示下载地址，不自动联网抓取。

真机联调时可以用更快的路径：在 `build/utools-payload/app` 里起 `python3 -m http.server 8000`，客人内 `Invoke-WebRequest http://10.0.2.2:8000/<文件> -OutFile ...` 只替换单个程序集。

## 5. 目录与运行数据

| 内容 | 位置 |
|---|---|
| 虚拟机库 | `~/Virtual Machines/*.upvm` |
| 安装源盘缓存 | `~/Library/Application Support/U Parallels Desktop/install-media/`（12 GiB 稀疏，首次创建自动生成，可删） |
| 应用支持 | `~/Library/Application Support/U Parallels Desktop/` |
| 共享目录（默认） | `~/U Parallels Shared` |
| 控制通道 | 回环 TCP `127.0.0.1:55101`（控制）/`55102`（共享盘） |
| 构建产物 | `build/`（已忽略） |
| SwiftPM 缓存 | `.build/`（已忽略） |

`config.json` 会记录 ISO 与本机共享目录的绝对路径，属于个人数据，不要提交或外发。

## 6. 工程文件

`UParallelsDesktop.xcodeproj` 由 `project.yml` 生成并提交，方便没有 XcodeGen 的贡献者直接打开。修改工程配置时：

1. 改 `Apps/UParallelsDesktop/project.yml`
2. 跑 `make project`
3. 把生成的工程一起提交

不要手改 `.pbxproj`，下次生成会被覆盖。

## 7. 排错

**`xcodegen: command not found`**
安装 XcodeGen，或直接使用已提交的 `.xcodeproj`。

**启动时报 "The application cannot be opened"**
确认产物是 `build/app/` 下刚构建的版本，并检查签名：

```bash
codesign --verify --deep --strict "build/app/U Parallels Desktop.app"
```

**创建向导或 `upd create` 报找不到 wimlib / mtools**
首次创建虚拟机要生成 NVMe 安装源盘，需要这两个 Homebrew 工具：`brew install wimlib mtools`。缓存生成一次后跨虚拟机复用。

**虚拟机启动报找不到 QEMU**
确认 `qemu-system-aarch64` 在 `PATH` 中，或安装到 `/opt/homebrew/bin`。应用会读取 `Config/versions.json` 里记录的最低版本。

**客人里 `U:` 不出现或剪贴板不同步**
先看客人 `C:\ProgramData\UParallels\utools-service.log` 与 `%LOCALAPPDATA%\UParallels\utools-agent.log`：Agent 负责 `U:` 与剪贴板，Service 只负责安装与代理通道。

**`swift build` 报平台版本不匹配**
确认 `Package.swift` 的 `platforms` 与 `project.yml` 的 `deploymentTarget` 都是 macOS 26。

**`dotnet publish` 找不到 Windows 运行时包**
确认使用 .NET 10 SDK，且 `EnableWindowsTargeting=true`；首次发布会从 NuGet 下载 win-arm64 运行时包。
