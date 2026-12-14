# 0016 U: 共享盘用 WinFsp 用户态文件系统

- 状态：已接受
- 日期：2026-12-14
- 相关决策：M2 第 1、2 问（盘符 `U:`、WinFsp）

## 背景

共享目录要在 Windows 里表现为盘符 `U:`，读写走宿主的真实目录。可选路径：

1. **SMB / 9p 客人侧客户端**：需要额外服务与凭据，9p 在 Windows 上驱动不成熟，SMB 要求宿主开共享。
2. **virtio-fs**：Windows 客人没有官方驱动（WinFsp 的 virtio-fs 方案在 ARM64 上不可用）。
3. **WinFsp + 自研文件系统**：客人侧进程实现文件操作回调，WinFsp 提供内核态文件系统外壳。

## 决定

用 **WinFsp.NET** 在客人侧实现用户态文件系统，盘符固定 `U:`，`FileSystemHost` 挂载，后端是把请求转发到宿主 `SharedFolderService` 的 TCP 通道。

实现要点（都是真机踩出来的）：

- `PersistentAcls = true` 且 `GetSecurityByName` 返回 `null` 描述符，由 WinFsp 自管默认 ACL。自己手搓 `RawSecurityDescriptor` 会报"安全描述符结构无效"，返回空数组会 `ACCESS_DENIED`。
- 目录 `open` 不能只信 `FILE_DIRECTORY_FILE` 标志：Windows 打开已存在目录时未必带该标志，宿主用 `stat` 兜底判定。
- `SetFileSize(allocationSize: true)` 只是预分配提示，不能当成真实截断，否则写 23 字节的文件会变成 4096 字节。

## 后果

- 客人侧多一个第三方运行时依赖（WinFsp），安装包需要内置 `winfsp.msi`；宿主侧仍然零第三方运行时依赖。
- 文件系统语义受 WinFsp 版本约束，升级需要回归：删除、重命名、时间戳、只读目录。
- 吞吐受"一次请求一次往返"限制，实测需要满足读写指标后写入 `docs/acceptance.md`。