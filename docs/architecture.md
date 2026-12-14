# 架构

> 本文描述已经确认的 v1 架构。所有决策的背景与备选见 `docs/adr/`。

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
                │      UPCore     │  配置、包、状态机、VZ 后端、代理客户端、
                │  (Swift Package)│  剪贴板桥、端口映射、库管理、日志
                └────────┬────────┘
                         ▼
                ┌─────────────────┐    vsock / virtio-fs   ┌──────────────────┐
                │ Virtualization  │◄──────────────────────►│ U Tools (C#)     │
                │  .framework     │                        │ 托盘/剪贴板/心跳  │
                └─────────────────┘                        └──────────────────┘
```

- `UPCore` 不依赖 SwiftUI 与 AppKit，可被 CLI、测试与未来的后端复用。
- `UPUI` 只放可复用视图（虚拟机画面包装、空状态等），不放业务状态。
- 应用目标只做窗口编排、命令与设置界面。

## 2. 模块职责

| 模块 | 职责 | 不做的事 |
|---|---|---|
| `UPCore.VMConfiguration` | 配置模型、校验、向前兼容的编解码 | 不碰磁盘与设备 |
| `UPCore.VMBundle` | `.upvm` 目录、原子写入、密钥、运行锁 | 不启动虚拟机 |
| `UPCore.VMLibrary` | 枚举、创建、按名查找 | 不持有运行中的虚拟机 |
| `UPCore.VirtualizationBackend` | 后端协议与状态机 | 不出现平台细节 |
| `UPCore.VZBackend` | 组装 VZ 设备图、生命周期 | 不读写配置文件 |
| `UPCore.GuestAgentClient`（M2） | vsock 握手、心跳、消息编解码 | 不直接读 NSPasteboard |
| `UPCore.ClipboardBridge`（M3） | 宿主剪贴板与代理之间同步 | 不处理文件内容本身 |
| `UPCore.PortForwarder`（M3） | 主机端口到客人 IP 的 TCP/UDP 转发 | 不做 NAT，NAT 由 VZ 提供 |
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
- `stop(force:)` 在 `starting` / `running` / `paused` 均可用；`force` 走 VZ 的强制停止。
- 任何状态迁移都通过 `BackendDelegate` 广播，GUI 与菜单栏只订阅、不轮询。
- 进程异常退出后，`runtime.lock` 里的 PID 不再存活，下次启动视为陈旧锁并清理，界面标记"上次异常退出"。

## 4. 启动数据流（M1 起）

1. `upd` 或 GUI 读取 `config.json`，`validate()` 通过后取得 `runtime.lock`。
2. `VZBackend` 按配置组装：EFI 引导器、ASIF 磁盘、virtio 网卡（NAT）、virtio 显卡、virtio 声卡、virtio-fs 共享目录、virtio-vsock、USB 键盘与指针设备。
3. 如需安装，额外挂载原版 ISO 与 `answer.iso` 两个 USB 光盘设备。
4. 启动后等待客人代理心跳；心跳上线即 `running`，界面从"启动中"切到画面。
5. 停止时先请求客人正常关机，超时后走 `stop(force:)`；无论成败都释放锁。

## 5. 配置与兼容

- `config.json` 是唯一事实来源；不写旁路状态文件。
- 写入采用"同目录临时文件 + 原子替换"，权限 `0600`。
- `schemaVersion` 只增不减；读到更高版本直接拒绝，不尝试猜测。
- 未知顶层字段保存在 `extras` 中原样写回，避免旧版本打开新配置时丢数据。
- `runtime.lock`、日志与 `answer.iso` 都是派生物，可安全删除。

## 6. 并发规则

- `VZBackend` 与所有 UI 状态都在主 actor；VZ 的回调切回主 actor 后再改状态。
- 文件 I/O、ISO 生成、镜像克隆放在后台任务，完成后回主 actor 更新模型。
- 不共享可变全局状态；`Log` 之外没有单例。
- Swift 6 严格并发开启，跨 actor 传递的类型必须 `Sendable`。

## 7. 错误处理

- 引擎错误统一为 `UPCoreError`，每个 case 带用户可读的中文描述。
- 界面展示"发生了什么 + 可以做什么"，技术细节进日志；日志不含剪贴板内容与密钥。
- CLI 失败写 stderr 并返回非零退出码；`--json` 模式下错误也输出结构化对象（M4）。

## 8. 安全边界

- 客人是半可信环境：只通过显式共享目录、带密钥的 vsock、用户配置的端口映射与宿主交互。
- 共享目录默认读写，用户可逐条设为只读；不自动共享整个家目录。
- 端口映射默认只绑定 `127.0.0.1`。
- 宿主端没有特权 helper，不需要 root。

## 9. 可替换后端

`VirtualizationBackend` 只暴露生命周期与校验；显示视图是 VZ 后端的专有实现，协议层不承诺跨后端可移植。v2 接 QEMU 时：

- QEMU 后端自己管理进程与 SPICE/VNC 画面；
- GUI 通过 `BackendDisplay` 抽象获得一个 `NSView`；
- 配置层复用 `VMConfiguration`，新增字段走 `extras` 或提升 `schemaVersion`。

## 10. 未来扩展点

- 快照（v1.1）：停机状态下克隆 ASIF 与配置，快照目录进 `.upvm/snapshots/`。
- 用户态桥接（v2）：`VZFileHandleNetworkDeviceAttachment` + 自研数据平面。
- 无人值守安装模板：应答文件模板化，支持不同语言与分区方案。
