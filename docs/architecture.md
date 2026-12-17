# 架构

> 本文描述当前已实现的 v1 架构。所有决策的背景与备选见 `docs/adr/`。

## 1. 分层

```
┌──────────────────────┐  ┌──────────────────────┐  ┌──────────────────────┐
│ UParallelsDesktop.app│  │        upd (CLI)     │  │ 菜单栏（GUI 进程内）  │
│ 库 / 虚拟机窗口 / 设置│  │ 创建 / 启停 / 列表     │  │ 快速启停 / 状态       │
└──────────┬───────────┘  └──────────┬───────────┘  └──────────┬───────────┘
           │                         │                         │
           └─────────────┬───────────┴─────────────────────────┘
                         ▼
                ┌─────────────────┐
                │      UPCore     │  配置、包、状态机、QEMU 进程管理、
                │  (Swift Package)│  TCP 通道、共享盘服务、VNC 画面
                └────────┬────────┘
                         ▼
                ┌─────────────────┐   TCP 127.0.0.1:55101/55102   ┌──────────────────┐
                │ QEMU (HVF)      │◄──────────────────────────────►│ U Tools (C#)     │
                │ aarch64 + virtio│      (NAT 客人 10.0.2.2)       │ Service + Agent  │
                └─────────────────┘                                └──────────────────┘
```

- `UPCore` 不依赖 SwiftUI 与 AppKit，可被 CLI、测试复用；画面由 `VNCView` 渲染。
- `UPUI` 只放可复用视图，不放业务状态。
- 应用目标只做窗口编排、命令与设置界面。

## 2. 模块职责

| 模块 | 职责 | 不做的事 |
|---|---|---|
| `UPCore.VMConfiguration` | 配置模型、校验、向前兼容的编解码 | 不碰磁盘与设备 |
| `UPCore.VMBundle` | `.upvm` 目录、原子写入、密钥、运行锁 | 不启动虚拟机 |
| `UPCore.VMLibrary` | 枚举、创建、按名查找 | 不持有运行中的虚拟机 |
| `UPCore.VirtualizationBackend` | 后端协议与状态机 | 不出现平台细节 |
| `UPCore.QEMU` | 组装 QEMU 命令行、进程生命周期、VNC 端口 | 不解析配置文件 |
| `UPCore.Install` | 应答文件与 `answer.iso`、NVMe 安装源盘缓存（`InstallMediaCache`） | 不启动虚拟机 |
| `UPCore.Agent` | TCP 控制通道、共享盘请求服务、剪贴板桥 | 不直接读 NSPasteboard |
| `UPCore.Disk` | ASIF/raw 磁盘创建与稀疏回收 | 不管理目录结构 |
| `UPUI` | 画面、空状态、可复用控件 | 不持有 VM 状态 |
| `upd` | 参数解析、输出、退出码 | 不实现虚拟化逻辑 |

## 3. 状态机

```
        start()                first heartbeat
stopped ────────► starting ──────────────────► running
   ▲                  │                           │  │
   │                  │ error                     │  │ pause()
   │                  ▼                           │  ▼
   │                error ◄───────────────────────┘ paused
   │                  │                              │
   │                  │ stop()                       │ resume()
   │                  ▼                              ▼
   └────────────── stopping ◄──────────────────── running
```

规则：

- 只有 `stopped` 与 `error` 可以 `start`；重复启动返回错误，不排队。
- `pause` 只在 `running` 有效，`resume` 只在 `paused` 有效。
- `stop(force:)` 在 `starting` / `running` / `paused` 均可用；`force` 直接结束 QEMU 进程。
- 任何状态迁移都通过 `BackendDelegate` 广播，GUI 与菜单栏只订阅、不轮询。
- 进程异常退出后，`runtime.lock` 里的 PID 不再存活，下次启动视为陈旧锁并清理，界面标记"上次异常退出"。

## 4. 启动数据流

1. `upd` 或 GUI 读取 `config.json`，`validate()` 通过后取得 `runtime.lock`。
2. `QEMUCommand` 按配置组装：EDK2 aarch64 固件 + 每台虚拟机自己的 NVRAM、ASIF 磁盘（`-drive if=none,id=disk0` + `virtio-blk-pci`）、virtio 网卡（`-nic user`，仅 NAT）、virtio-gpu + ramfb、virtio 声卡、`virtio-9p` 共享目录、`virtio-serial` 已废弃，通道改走 TCP。
3. 安装期（`install.completed == false`）：`InstallMediaCache` 生成或复用 NVMe 安装源盘，`QEMUCommand` 挂 `nvme`（`addr=0x5`）与 `answer.iso`、U Tools 光盘；固件按 NVRAM 模板里的 "Windows Setup" 启动项直接进入 WinPE。原版 ISO 只在生成缓存时读取。安装完成后（首次登录 U Tools 连回控制通道，写入 `install.completed`）不再挂这些安装介质。
4. QEMU 暴露 VNC（仅 `127.0.0.1`，随机端口），`VMSession` 读取端口后用 `VNCView` 显示。
5. 客人内 U Tools Agent 连上 `10.0.2.2:55101`（控制）与 `55102`（共享盘数据），发出 `Hello`；宿主收到即认为 `running`。
6. 停止时先请求客人正常关机，超时后结束进程；无论成败都释放锁、清理 VNC 端口转发。

## 5. U Tools 组件

客人内是两个进程，原因见 ADR-0015：

| 进程 | 身份 | 职责 |
|---|---|---|
| `UToolsService` | `LocalSystem`，会话 0 | 安装与升级、开机自启、代理通道宿主侧、跨会话状态 |
| `UTools.Agent` | 登录用户，交互会话 | 托盘、剪贴板、`U:` 盘挂载（WinFsp） |

两者通过客人内回环 TCP `127.0.0.1:55201` 通信（ADR-0018），帧格式与宿主通道一致，见 `docs/protocol.md`。

## 6. 通道拓扑

```
宿主 UPCore ──TCP 55101（控制，Hello/状态/剪贴板）──► 客人 10.0.2.2
宿主 UPCore ──TCP 55102（数据，共享盘请求/响应）────► 客人 10.0.2.2
客人 Agent ──TCP 127.0.0.1:55201──► 客人 Service
```

- 客人只能主动连接：QEMU 的 `-nic user` 不提供入站端口，因此宿主监听、客人连入。
- 帧 = 12 字节头（`len`/`op`/`status`/`id`）+ 负载，见 `docs/protocol.md`。
- 共享盘的文件系统调用由客人侧 `UTools.Volume` 发出，宿主 `SharedFolderService` 在 `~/U Parallels Shared`（或配置的目录）内执行，路径做越界校验。

## 7. 配置与兼容

- `config.json` 是唯一事实来源；不写旁路状态文件。
- 写入采用"同目录临时文件 + 原子替换"，权限 `0600`。
- `schemaVersion` 只增不减；读到更高版本直接拒绝，不尝试猜测。
- 未知顶层字段保存在 `extras` 中原样写回，避免旧版本打开新配置时丢数据。
- `runtime.lock`、日志、`answer.iso`、`runtime/gpu-ready` 都是派生物，可安全删除。

## 8. 并发规则

- `VMSession` 与所有 UI 状态都在主 actor；QEMU 回调切回主 actor 后再改状态。
- 文件 I/O、ISO 生成、镜像克隆放在后台任务，完成后回主 actor 更新模型。
- 通道读写各有独立线程/任务，写侧加锁，请求按 `id` 配对，超时 30 s。
- Swift 6 严格并发开启，跨 actor 传递的类型必须 `Sendable`。

## 9. 错误处理

- 引擎错误统一为 `UPCoreError`，每个 case 带用户可读的中文描述。
- 界面展示"发生了什么 + 可以做什么"，技术细节进日志；日志不含剪贴板内容与密钥。
- CLI 失败写 stderr 并返回非零退出码。

## 10. 安全边界

- 客人是半可信环境：只通过显式共享目录、回环 TCP 通道与宿主交互。
- 通道只监听 `127.0.0.1`，VNC 同样只绑回环；不对局域网暴露。
- 共享目录默认读写，用户可逐条设为只读；不自动共享整个家目录；宿主侧拒绝越界路径。
- 宿主端没有特权 helper，不需要 root。

## 11. 可替换后端

`VirtualizationBackend` 只暴露生命周期与校验；显示视图目前只实现 VNC。配置层复用 `VMConfiguration`，新增字段走 `extras` 或提升 `schemaVersion`。