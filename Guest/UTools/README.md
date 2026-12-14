# U Tools

运行在 Windows 11 ARM64 客人里的配套组件。

## 组成

| 项目 | 作用 |
|---|---|
| `UTools.Agent` | 托盘常驻：剪贴板监听、vsock 心跳、时间同步、分辨率上报 |
| `UTools.Installer` | 首次登录时静默安装驱动、WinFsp、共享盘服务与代理 |

## 构建

在 macOS 或 Windows 上：

```bash
dotnet build UTools.Agent/UTools.Agent.csproj -p:EnableWindowsTargeting=true
```

发布单文件目录：

```bash
dotnet publish UTools.Agent/UTools.Agent.csproj \
  -c Release -r win-arm64 --self-contained true \
  -o ../../build/tools/agent
```

## 约束

- 目标框架固定 `net10.0-windows`，与 ADR-0007 一致。
- 只依赖 WinFsp 与 virtio-win，其他第三方库需先写 ADR。
- 代理不做提权操作；驱动与 WinFsp 的安装由安装器以管理员权限完成。
- 剪贴板必须运行在交互会话，因此代理是托盘应用而不是 Windows 服务。
