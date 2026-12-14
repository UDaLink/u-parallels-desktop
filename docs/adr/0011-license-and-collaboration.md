# 0011 许可证与协作规范

- 状态：已接受
- 日期：2026-12-14
- 相关决策：Q9、Q10

## 背景

项目要开源，且虚拟化领域专利密集。许可证与协作流程一旦定下，后期修改成本极高。

## 决策

- 许可证：Apache-2.0，附 `LICENSE` 全文、每个源文件的 SPDX 头、`NOTICE` 列出第三方组件。
- 协作：主干开发，`main` 保护，所有改动走 PR；提交信息遵循 Conventional Commits；`release-please` 维护 CHANGELOG 与版本号。
- CI：GitHub Actions，`macos-26` arm64 runner，跑构建、单元测试、`swift-format` 严格检查、客人组件构建与文档死链检查。
- 集成测试与性能测试只在本地跑：托管 runner 没有嵌套虚拟化。
- 仓库创建与首次 push 由维护者明确同意后再做。

## 备选

- MIT：更短更宽松，但没有专利授权条款。
- GPL-3.0：会挡住公司内部使用，与"扩展性极好"的目标冲突。
- GitFlow：对单人项目是纯负担。

## 后果

- 贡献者默认授予专利许可，减少法律不确定性。
- 第三方组件以独立进程/独立安装包分发，不与 Apache-2.0 代码链接。
- 版本号唯一来源是 release-please 的 manifest；`UPCore.version` 与 `project.yml` 的 `MARKETING_VERSION` 必须同步，由脚本校验。
