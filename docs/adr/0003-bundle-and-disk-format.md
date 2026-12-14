# 0003 虚拟机包与磁盘格式：.upvm + ASIF

- 状态：已接受
- 日期：2026-12-14
- 相关决策：Q7

## 背景

需要一种既方便备份迁移、又能被 VZ 直接使用、还能为 v1.1 快照留出空间的落盘方式。候选包括 raw 稀疏文件、sparsebundle、ASIF（Apple Sparse Image Format）与自定义单文件容器。

## 决策

- 每台虚拟机是一个 `.upvm` 目录包，Finder 中显示为单个文件。
- 固定布局：`config.json`、`disk.asif`、`NVRAM.bin`、`answer.iso`、`guest-secret`、`runtime.lock`、`logs/`。
- 磁盘使用 ASIF，默认上限 64 GB，按需分配，支持 TRIM 回收。
- `config.json` 带 `schemaVersion`，未知顶层字段原样保留。

## 备选

- raw 稀疏文件：兼容性最好，但空间只增不减，备份重。
- sparsebundle：band 级增量友好，但 I/O 多一层，随机性能不如 ASIF。
- 自定义单文件容器：要自己实现容器与文件系统映射，出错即整盘报废。

## 后果

- 最低系统版本抬到 macOS 26；这是有意的取舍，换来稀疏分配与 TRIM。
- 备份与迁移等同于拷贝目录；克隆可用 APFS `clonefile` 秒级完成。
- 快照（v1.1）在停机状态下克隆 ASIF 与配置，不需要改包格式。
