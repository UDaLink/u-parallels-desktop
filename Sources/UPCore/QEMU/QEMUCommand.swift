// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Builds the QEMU command line for one VM. Device addresses are pinned so the
/// pre-seeded UEFI boot entry in the NVRAM template
/// (`PciRoot(0x0)/Pci(0x5,0x0)/NVMe(0x1,...)/HD(1,GPT,...)`) keeps pointing at
/// the Windows setup media: `addr=0x5` is the NVMe install source disk.
enum QEMUCommand {
    static func arguments(
        configuration: VMConfiguration,
        bundle: VMBundle,
        environment: QEMUEnvironment,
        runtimeDirectory: URL,
        vncSocketURL: URL?,
        mediaCache: InstallMediaCache = InstallMediaCache()
    ) throws -> [String] {
        let diskURL = bundle.url.appendingPathComponent(configuration.storage.diskImage)
        guard FileManager.default.fileExists(atPath: diskURL.path) else {
            throw UPCoreError.invalidConfiguration("磁盘镜像不存在：\(configuration.storage.diskImage)")
        }
        let nvramURL = bundle.url.appendingPathComponent(configuration.boot.variableStore)
        guard FileManager.default.fileExists(atPath: nvramURL.path) else {
            throw UPCoreError.invalidConfiguration("NVRAM 不存在：\(configuration.boot.variableStore)")
        }

        let installing = !configuration.install.completed
        var installMediaURL: URL?
        if installing {
            guard let isoPath = configuration.install.isoPath else {
                throw UPCoreError.invalidConfiguration("没有设置 Windows 安装镜像")
            }
            guard let mediaURL = mediaCache.existingMedia(forISOAt: URL(fileURLWithPath: isoPath)) else {
                throw UPCoreError.invalidConfiguration("安装源盘尚未生成：请重新创建虚拟机。")
            }
            installMediaURL = mediaURL
        }

        let qmpURL = runtimeDirectory.appendingPathComponent("qmp.sock")
        let serialURL = runtimeDirectory.appendingPathComponent("serial.log")
        let memoryMegabytes = configuration.resources.memorySizeBytes / 1_048_576
        let gpuReady = FileManager.default.fileExists(atPath: bundle.gpuReadyURL.path)

        var arguments: [String] = [
            "-machine", "virt,accel=hvf,highmem=on",
            "-cpu", "host",
            "-smp", "\(configuration.resources.cpuCount)",
            "-m", "\(memoryMegabytes)M",
            "-name", configuration.name,
            "-rtc", "base=localtime,clock=host",
            "-nic", "none",

            "-drive", "if=pflash,format=raw,readonly=on,file=\(environment.firmwareURL.path)",
            "-drive", "if=pflash,format=raw,file=\(nvramURL.path)",

            "-drive",
            "file=\(diskURL.path),if=none,id=disk0,format=raw,cache=writeback,discard=unmap",
            "-device", "virtio-blk-pci,drive=disk0,addr=0x1",
        ]

        // 安装期：NVMe 安装源盘（固件从 NVRAM 里的 "Windows Setup" 启动项进入
        // 它的 WinPE），加应答光盘与 U Tools 光盘。
        if let installMediaURL {
            arguments += [
                "-drive", "file=\(installMediaURL.path),if=none,id=src0,format=raw,readonly=on",
                "-device", "nvme,drive=src0,serial=\(InstallMediaCache.deviceSerial),addr=0x5",
            ]
        }

        arguments += ["-device", "qemu-xhci,id=xhci,addr=0x3"]

        if installing {
            arguments += [
                "-drive",
                "file=\(bundle.answerISOURL.path),media=cdrom,readonly=on,if=none,id=ans0",
                "-device", "usb-storage,drive=ans0",
            ]
            // The first-logon command in answer.iso scans optical drives for
            // \utools\uinstall.cmd, so U Tools has to be visible as a CD-ROM.
            if let toolsISO = ComponentStore().existingToolsISO() {
                arguments += [
                    "-drive",
                    "file=\(toolsISO.path),media=cdrom,readonly=on,if=none,id=tools0",
                    "-device", "usb-storage,drive=tools0",
                ]
            }
        }

        arguments += [
            "-device", "usb-kbd",
            "-device", "usb-tablet",
            "-device", gpuReady ? "virtio-gpu-pci,addr=0x2" : "ramfb",
        ]

        var netArguments = ["user,id=net0"]
        for forward in configuration.network.portForwards {
            let protocolName = forward.transport.rawValue
            netArguments.append(
                "hostfwd=\(protocolName)::\(forward.hostPort)-:\(forward.guestPort)")
        }
        arguments += ["-netdev", netArguments.joined(separator: ",")]
        arguments += ["-device", "virtio-net-pci,netdev=net0,addr=0x4"]

        let agentControlSocketURL = runtimeDirectory.appendingPathComponent("agent-ctl.sock")
        let agentDataSocketURL = runtimeDirectory.appendingPathComponent("agent-fs.sock")
        arguments += []

        arguments += [
            "-serial", "file:\(serialURL.path)",
            "-qmp", "unix:\(qmpURL.path),server=on,wait=off",
        ]

        if let vncSocketURL {
            arguments += [
                "-display", "none",
                "-vnc", "unix:\(vncSocketURL.path),share=force-shared",
            ]
        } else {
            arguments += ["-display", "cocoa,show-cursor=on"]
        }

        if !configuration.audio.playback {
            arguments += ["-audiodev", "none,id=audio0"]
        }

        return arguments
    }
}
