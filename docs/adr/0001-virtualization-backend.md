# 0001 虚拟化后端：VZ 单后端 + 协议抽象

- 状态：已接受
- 日期：2026-12-14
- 相关决策：Q1

## 背景

项目只服务 Apple Silicon，客人是 Windows 11 ARM64。可选的虚拟化底座有三类：Apple Virtualization.framework（VZ）、QEMU + Hypervisor.framework、以及基于现成项目的二次开发。

VZ 的 CPU 与内存路径接近原生，崩溃面小，包体小；代价是设备模型固定为 virtio、没有 3D、没有虚拟 TPM、桥接需要受限授权。QEMU 功能全，但需要打包整个 QEMU，显示与输入链路复杂，包体上百 MB。

## 决策

v1 只实现 VZ 后端，但内部通过 `VirtualizationBackend` 协议隔离生命周期与校验。GUI、CLI 与测试只依赖协议，不直接依赖 VZ 类型（显示视图除外）。

## 备选

- 纯 QEMU：功能最全，但性能与包体不符合"个人每天用"的目标。
- 双后端同时做：v1 工期翻倍，且 QEMU 后端会拖累 UI 抽象过早复杂化。
- Fork UTM / VirtualBuddy：起步快，但继承上游架构与 UI 包袱，长期受牵制。

## 后果

- 正面：启动快、资源开销低、崩溃面小、代码量可控。
- 负面：没有 3D、没有内置快照、桥接受限、USB 直通受限，这些写进 `docs/limitations.md`。
- 协议层必须保持克制：只抽象生命周期与校验，不承诺跨后端可移植的画面。v2 接 QEMU 时再引入 `BackendDisplay`。
