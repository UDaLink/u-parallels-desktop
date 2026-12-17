# 参考资料

按用途分组，只保留真正影响过设计的来源。

## 同类实现

- [VirtualBuddy](https://github.com/insidegui/VirtualBuddy)：VZ 原生 macOS 应用，工程结构、画面视图、库管理的参考。
- [tart](https://github.com/cirruslabs/tart)：VZ 命令行工具，验证了 Windows 11 ARM 在 VZ 上的可行性、virtio-fs 共享目录与 WinFsp 路径。
- [UTM](https://github.com/utmapp/UTM)：QEMU 后端的交互与库管理参考，v2 的对照。
- [Viable](https://github.com/insidegui/Viable)：VZ 运行 Windows 11 ARM 的早期尝试，安装流程与限制说明有参考价值。

## Apple 文档

- [Virtualization](https://developer.apple.com/documentation/virtualization)：框架总览。
- [VZBridgedNetworkDeviceAttachment](https://developer.apple.com/documentation/virtualization/vzbridgednetworkdeviceattachment)：桥接需要受限授权的依据。
- [com.apple.vm.networking](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.vm.networking)：授权说明。
- [VZFileHandleNetworkDeviceAttachment](https://developer.apple.com/documentation/virtualization/vzfilehandlenetworkdeviceattachment)：用户态网络后端的入口。

## 客人组件

- [virtio-win](https://github.com/virtio-win/virtio-win-pkg-scripts)：Windows 驱动包与文档。
- [virtio-win: Windows 11 ARM64 安装](https://virtio-win.github.io/Knowledge-Base/Windows-arm64-vm-using-qemu)：驱动加载与检查绕过的操作细节。
- [virtio-fs Windows HowTo](https://virtio-fs.gitlab.io/howto-windows.html)：WinFsp 与 virtiofs 服务安装。
- [WinFsp](https://github.com/winfsp/winfsp)：Windows 文件系统代理。

## 安装介质工具

- [wimlib](https://wimlib.net/)：WIM 读取、拆分（`wimlib-imagex split`）与导出，生成 `install.swm` 分卷。
- [mtools](https://www.gnu.org/software/mtools/)：不挂载直接读写 FAT 卷，把安装文件写进 `install-media.raw`。

## 文章与案例

- [Running Windows 11 with macOS Virtualization.framework](https://mustafaakin.dev/blog/windows-on-tart/)：VZ 上 Windows 的驱动、TPM 与共享目录实践。
- [Two translation layers and a TPM you have to fake](https://deland.hashnode.dev/two-translation-layers-and-a-tpm-you-have-to-fake-windows-on-apple-silicon)：Windows on Apple Silicon 的限制梳理。

链接仅作参考，代码与结论以本仓库的实测为准。
