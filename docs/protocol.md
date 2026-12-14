# 协议

> 宿主 UPCore 与客人 U Tools 之间、客人 Service 与 Agent 之间的帧格式与消息。改动协议时必须同步更新本文与相关编解码代码。

## 1. 传输

| 通道 | 监听方 | 监听地址 | 连接方 | 帧格式 |
|---|---|---|---|---|
| 控制 | 宿主 `ControlLink` | `127.0.0.1:55101` | 客人 `ControlChannel` 连 `10.0.2.2:55101` | JSON 帧 |
| 数据 | 宿主 `SharedFolderService` | `127.0.0.1:55102` | 客人 `FsChannel` 连 `10.0.2.2:55102` | 二进制帧 |
| 代理 | 客人 `UToolsService` | 客人 `127.0.0.1:55201` | 客人 `UTools.Agent` | JSON 帧 |

QEMU 的 `-nic user` 不提供入站端口映射，所以方向固定为"客人连宿主"；客人内部同理由 Service 监听、Agent 连入。

## 2. JSON 帧（控制通道、代理通道）

```
uint32  payloadLength   小端，负载字节数
byte[]  payload         UTF-8 JSON
```

负载是一个 `ControlMessage`，字段用短名，空字段不写：

```json
{ "op": "hello", "v": 1, "tools": "0.2.0", "share": true, "gpu": true }
```

`op` 取值：

| `op` | 方向 | 含义 |
|---|---|---|
| `hello` | 客人 → 宿主；Agent → Service | 握手：`v`、`tools`、`gpu`、`share` |
| `ping` / `pong` | 双向 | 保活，宿主任意 `ping`，客人回 `pong` |
| `clip` | 双向 | 纯文本剪贴板，正文在 `text` |
| `log` | 客人 → 宿主 | 客人把 WARN 以上日志带给宿主，正文在 `message` |

`hello` 的 `share` 表示 `U:` 是否已挂载，Guest 在挂载状态变化时重发 `hello` 让宿主刷新状态；宿主以收到第一条合法 `hello` 作为"客人已就绪"。

## 3. 二进制帧（数据通道）

```
uint32  bodyLength   小端，负载字节数（不含 12 字节头）
uint16  op           操作码
uint16  status       状态码（请求填 0）
uint32  id           请求序号（响应原样带回）
byte[]  body
```

- 大端/小端统一为**小端**，Swift 与 C# 都用显式 `littleEndian` 读写。
- `bodyLength` 上限 16 MiB，超过即视为协议错误并断开。
- 请求与响应共用 `id` 配对，30 s 未响应视为超时并断开重连。
- 单次 `read`/`write` 由调用方分片，建议不超过 1 MiB，避免长时间占用通道。

`op` 与 `UTools.Protocol.FsOp` 一致：

| op | 名称 | 请求体 | 响应体 |
|---|---|---|---|
| `1` | `Stat` | 路径（u32 字节数 + UTF-8） | `FsAttrs` |
| `2` | `List` | 路径 | 条目数 + 每条（名字、`FsAttrs`） |
| `3` | `Open` | 路径、访问标志、`create`、`directory` | 句柄（u64） |
| `4` | `Read` | 句柄、偏移（i64）、长度（u32） | 数据 |
| `5` | `Write` | 句柄、偏移、数据 | 写入字节数（u32） |
| `6` | `Truncate` | 句柄、新长度 | 空 |
| `7` | `Rename` | 旧路径、新路径 | 空 |
| `8` | `Unlink` | 路径 | 空 |
| `9` | `Mkdir` | 路径 | 空 |
| `10` | `Close` | 句柄 | 空 |
| `11` | `Flush` | 句柄 | 空 |
| `12` | `FStat` | 句柄 | `FsAttrs` |

`FsAttrs` 字段：`attributes`（Win32 位，`0x10` 目录、`0x80` 普通文件）、`fileSize`、`allocationSize`、`creationTime`、`lastAccessTime`、`lastWriteTime`、`changeTime`、`indexNumber`、`hardLinks`。时间一律是 Windows FILETIME ticks（100 ns 自 1601-01-01 UTC），两端都不做时区换算。

`status`：`0` 成功，其余为 POSIX 风格错误码（`ENOENT`=2、`EACCES`=13、`EISDIR`=21、`EINVAL`=22 等），客人侧 `FsChannel` 直接透传给 WinFsp，由 WinFsp 转成 Win32 错误。

路径约束：

- 一律相对共享根，`..`、绝对路径、空路径在宿主侧被拒绝。
- 宿主用 `realpath` 校验最终路径仍在共享根内，符号链接不能越界。
- 目录 `open` 不要求 `directory` 标志：Windows 打开已存在目录时未必带 `FILE_DIRECTORY_FILE`，宿主会用 `stat` 兜底判断。

## 4. 版本策略

- `hello.v` 只有宿主与客人一致时才建立会话；不一致时宿主记日志并提示"U Tools 需要更新"。
- 新增 `op` 不升版本；改变既有负载布局必须升版本。
- 未知 `op` 必须被忽略而不是断开，方便灰度。