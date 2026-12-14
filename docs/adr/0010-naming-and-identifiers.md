# 0010 命名与标识符

- 状态：已接受
- 日期：2026-12-14
- 相关决策：Q11

## 背景

同一功能在菜单、设置、文档、日志、代码里出现多个名字，会让搜索、支持与本地化全部变难。项目从一开始就要一套唯一命名。

## 决策

| 位置 | 取值 |
|---|---|
| 产品名 | `U Parallels Desktop`，任何界面与文档都不缩写 |
| 仓库名 | `u-parallels-desktop` |
| Bundle ID | `com.udalink.uparallels` |
| CLI 可执行文件 | `upd`，唯一允许的缩写，仅出现在命令行与脚本 |
| 虚拟机包扩展名 | `.upvm` |
| Windows 客户机组件 | `U Tools`，安装包、开始菜单、服务名统一 |
| Swift 模块 | `UPCore`、`UPUI`、`upd` |

对应的 Swift 常量在 `UPCore.swift`：`productName`、`version`、`bundleIdentifier`、`cliName`、`bundleExtension`。界面与文档引用常量或同一字符串，不另起别名。

## 备选

- 界面使用 `U Parallels` 简写：更短，但文档与截图会分裂。
- 全面使用 `UPD`：打字省，可读性差，也不像产品名。
- 使用个人域名做 Bundle ID：作者没有稳定域名，GitHub 用户名更可控。

## 后果

- 新增命令、菜单项、设置项时，名称必须能在这张表里找到归属。
- 改 Bundle ID 会影响签名、偏好设置与库索引路径，非必要不改。
- 日志子系统固定为 `com.udalink.uparallels`，支持脚本依赖它做过滤。
