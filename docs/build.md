# 构建与签名

## 1. 环境

| 组件 | 版本 | 用途 |
|---|---|---|
| macOS | 26+ | 运行与构建 |
| Xcode | 27 | Swift 6.4、macOS SDK |
| Swift | 6.4 | 命令行构建 |
| XcodeGen | 2.4+ | 由 `project.yml` 生成工程 |
| .NET SDK | 10 | 构建 U Tools（可选） |

安装 XcodeGen：

```bash
brew install xcodegen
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

应用必须携带 `com.apple.security.virtualization` 权限，否则创建 `VZVirtualMachine` 时会失败。检查：

```bash
codesign -dv --entitlements :- "build/app/U Parallels Desktop.app"
```

应看到 `Signature=adhoc` 与 `com.apple.security.virtualization`。

要换成 Developer ID（需要付费账号），不要修改受版本控制的文件，创建 `Config/Signing.local.xcconfig` 并在本地覆盖：

```
DEVELOPMENT_TEAM = YOURTEAMID
CODE_SIGN_IDENTITY = Developer ID Application
```

该文件已被 `.gitignore` 忽略。

## 4. 客人组件

```bash
dotnet build Guest/UTools/UTools.Agent/UTools.Agent.csproj -p:EnableWindowsTargeting=true
dotnet publish Guest/UTools/UTools.Agent/UTools.Agent.csproj \
  -c Release -r win-arm64 --self-contained true -o build/tools/agent
```

U Tools 安装镜像的生成在 M2 接入 `make tools`。

## 5. 目录与运行数据

| 内容 | 位置 |
|---|---|
| 虚拟机库 | `~/Virtual Machines/*.upvm` |
| 应用支持 | `~/Library/Application Support/U Parallels Desktop/` |
| 控制通道（M4） | `~/Library/Application Support/U Parallels Desktop/control.sock` |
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

**虚拟机启动时报缺少权限**
检查 `codesign -d --entitlements` 是否包含 `com.apple.security.virtualization`。用 Xcode 直接运行可执行文件（而不是 `.app`）不会带权限，必须通过 `make app` 或 Xcode 的 scheme 运行。

**`swift build` 报平台版本不匹配**
确认 `Package.swift` 的 `platforms` 与 `project.yml` 的 `deploymentTarget` 都是 macOS 26。

**`dotnet publish` 找不到 Windows 运行时包**
确认使用 .NET 10 SDK，且 `EnableWindowsTargeting=true`；首次发布会从 NuGet 下载 win-arm64 运行时包。
