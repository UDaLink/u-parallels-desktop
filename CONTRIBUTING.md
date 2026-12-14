# 贡献指南

感谢你愿意改进 U Parallels Desktop。这个项目按"可长期维护的开源工具"来要求自己，下面的规则不是形式主义，是为了让每次改动都能被审查、回滚和复现。

## 行为准则

参与即表示同意 [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)。

## 开发环境

- Apple Silicon Mac，macOS 26+
- Xcode 27（含 Swift 6.4）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)：`brew install xcodegen`
- .NET 10 SDK：仅修改 `Guest/UTools/` 时需要

首次准备：

```bash
make project
make test
```

## 构建与测试

| 命令 | 作用 |
|---|---|
| `make build` | 编译 Swift Package（UPCore、UPUI、upd） |
| `make test` | 单元测试 |
| `make app` | 构建 `.app`（ad-hoc 签名） |
| `make cli` | 构建 `build/bin/upd` |
| `make lint` | `swift-format` 严格检查 |
| `make format` | 自动格式化 |
| `make ci` | 本地跑一遍 CI 的全部检查 |
| `make integration` | 真机集成测试（M3 起，需已安装 Windows） |
| `make bench` | 性能基线（M5 起） |

集成测试与性能测试不在 GitHub 托管 CI 上跑：runner 没有嵌套虚拟化，跑不了真实的 Windows 客人。

## 分支与提交

- 主干开发：`main` 受保护，所有改动走 PR，包括维护者自己的改动。
- 提交信息遵循 [Conventional Commits](https://www.conventionalcommits.org/)：
  - `feat:` 新功能
  - `fix:` 修复
  - `docs:` 文档
  - `refactor:` 不改变行为的重构
  - `test:` 测试
  - `build:` / `ci:` 构建与流水线
  - `chore:` 杂项
- 一个 PR 只做一件事；格式化、重命名不要混进功能提交。
- 版本号与 CHANGELOG 由 release-please 维护，不要手改。

## 代码风格

- Swift 使用 4 空格缩进、120 列宽，由仓库根目录 `.swift-format` 约束；提交前跑 `make format`。
- C# 使用 4 空格缩进，启用 nullable，遵循 `.editorconfig`。
- 公开类型与协议写文档注释；日志走 `UPCore.Log` 的分类，不直接 `print`。
- 界面文案不硬编码在视图里，统一进 `Localizable.xcstrings`；中文是源语言，英文同步翻译。
- 命名遵循 [ADR-0010](docs/adr/0010-naming-and-identifiers.md)：产品名 `U Parallels Desktop`，CLI 名 `upd`，包扩展名 `.upvm`，客人组件 `U Tools`。

## 架构与依赖

- 改变模块边界、数据格式、进程模型、网络模型，先提 ADR（`docs/adr/`），再改代码。
- 宿主端不新增第三方运行时依赖；确需新增时，ADR 里写清替代方案、许可证和维护成本。
- 客人端只允许 WinFsp 与 virtio-win 两个外部组件，版本在 `Config/versions.json` 钉死。

## 不要提交

- 构建产物：`build/`、`.build/`、`DerivedData/`
- 虚拟机与镜像：`*.upvm/`、`*.iso`、`*.asif`
- 个人配置与密钥：`*.local.xcconfig`、`.env`
- 任何包含本机绝对路径的文件（`config.json` 属运行时数据，不进仓库）

## PR 检查单

- [ ] `make ci` 通过
- [ ] 新增行为有测试或验收步骤
- [ ] 涉及架构/依赖时附 ADR
- [ ] 文档与界面文案使用统一命名
- [ ] 没有提交构建产物、镜像或个人路径
- [ ] CHANGELOG 由 release-please 生成，未手改

## 安全问题

不要开公开 Issue，按 [SECURITY.md](SECURITY.md) 私下报告。
