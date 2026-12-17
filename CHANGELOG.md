# Changelog

本文件由 release-please 根据 Conventional Commits 生成，请勿手工编辑条目结构。

## [0.2.0](https://github.com/UDaLink/u-parallels-desktop/compare/u-parallels-desktop-v0.1.0...u-parallels-desktop-v0.2.0) (2026-12-17)


### Features

* **agent:** add virtio-serial control and data channels ([1604f98](https://github.com/UDaLink/u-parallels-desktop/commit/1604f98afbd6a9c76232b2775623c4ed63aac11c))
* **engine:** attach the U Tools ISO so first logon can install it ([c101980](https://github.com/UDaLink/u-parallels-desktop/commit/c101980b4ec2fb31c481c9ed01ccd59b1e2655aa))
* **m1:** boot Windows 11 ARM64 with QEMU/HVF ([6c28e12](https://github.com/UDaLink/u-parallels-desktop/commit/6c28e12a7dbd99eacd1740356f08704fa17cc93a))
* **tools:** share a Windows drive and sync text over TCP channels ([13e7835](https://github.com/UDaLink/u-parallels-desktop/commit/13e783508e6fddf2f8bbcc6a55c580c0ea0fb9b3))


### Bug Fixes

* **ui:** match the VM window to the 16:10 guest aspect ([1c544a0](https://github.com/UDaLink/u-parallels-desktop/commit/1c544a017830a5560818bbb9d09beef551f636a8))


### Performance Improvements

* **install:** boot Windows Setup from a cached NVMe install media ([b8660e7](https://github.com/UDaLink/u-parallels-desktop/commit/b8660e7211545e504d49f35ffc3287a6d82a3b74))

## [Unreleased]

### Added

- M0：仓库骨架、Apache-2.0 许可证、贡献指南、安全策略与行为准则
- M0：Swift Package（`UPCore`、`UPUI`、`upd`）与 SwiftUI 应用外壳
- M0：`.upvm` 配置模型、包管理、运行锁、虚拟机库枚举
- M0：12 篇架构决策记录、验收标准、已知限制、构建文档
- M0：GitHub Actions CI、release-please 配置、本地 Makefile 与校验脚本
