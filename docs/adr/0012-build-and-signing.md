# 0012 构建与签名：ad-hoc 本地构建

- 状态：已接受
- 日期：2026-12-14
- 相关决策：Q8

## 背景

应用需要 `com.apple.security.virtualization` 权限才能创建虚拟机。正式分发需要 Developer ID 与公证，但项目当前是个人使用与开源源码分发。

## 决策

- 默认使用 ad-hoc 签名，`CODE_SIGN_IDENTITY = -`，`DEVELOPMENT_TEAM` 留空。
- 签名配置集中在 `Apps/UParallelsDesktop/Config/Signing.xcconfig`，本地覆盖写入 `Signing.local.xcconfig`（已忽略）。
- CI 只验证"能构建"，`CODE_SIGNING_ALLOWED=NO`，不碰证书与公证。
- 不提供预编译二进制；使用者自行构建。

## 备选

- Developer ID + 公证 + dmg：体验最好，需要付费账号与证书管理，当前没有分发计划。
- 只发源码不给构建脚本：门槛过高。
- Mac App Store：沙盒限制共享目录、vsock 与任意 ISO 访问，不可行。

## 后果

- 换机器需要重新构建；Gatekeeper 可能要求右键打开。
- 仓库结构已为 Developer ID 预留：只需提供 `DEVELOPMENT_TEAM` 与证书，不改工程结构。
- 构建产物落在 `build/`，不进版本库。
