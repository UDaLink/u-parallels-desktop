// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Locations of the QEMU runtime and its firmware. QEMU is an external
/// dependency for v1; every path can be overridden for development.
public struct QEMUEnvironment: Sendable {
    public let binaryURL: URL
    public let firmwareURL: URL
    public let variableStoreTemplateURL: URL

    public static func detect() throws -> QEMUEnvironment {
        let fileManager = FileManager.default

        let binaryCandidates: [String] = [
            ProcessInfo.processInfo.environment["UP_QEMU_BIN"] ?? "",
            "/opt/homebrew/bin/qemu-system-aarch64",
            "/usr/local/bin/qemu-system-aarch64",
        ]
        guard
            let binaryPath = binaryCandidates.first(where: {
                !$0.isEmpty && fileManager.isExecutableFile(atPath: $0)
            })
        else {
            throw UPCoreError.invalidConfiguration(
                "找不到 QEMU。请先运行 brew install qemu，或设置 UP_QEMU_BIN。")
        }
        let binaryURL = URL(fileURLWithPath: binaryPath)

        let prefix = binaryURL.deletingLastPathComponent().deletingLastPathComponent()
        let firmwareCandidates: [String] = [
            ProcessInfo.processInfo.environment["UP_QEMU_FIRMWARE"] ?? "",
            prefix.appendingPathComponent("share/qemu/edk2-aarch64-code.fd").path,
            "/opt/homebrew/share/qemu/edk2-aarch64-code.fd",
            "/usr/local/share/qemu/edk2-aarch64-code.fd",
        ]
        guard
            let firmwarePath = firmwareCandidates.first(where: {
                !$0.isEmpty && fileManager.fileExists(atPath: $0)
            })
        else {
            throw UPCoreError.invalidConfiguration(
                "找不到 QEMU 的 AArch64 UEFI 固件 edk2-aarch64-code.fd。")
        }

        guard
            let templateURL = Bundle.module.url(
                forResource: "edk2-aarch64-vars",
                withExtension: "fd.gz",
                subdirectory: "Resources/qemu"
            )
        else {
            throw UPCoreError.invalidConfiguration("安装包缺少 QEMU NVRAM 模板。")
        }

        return QEMUEnvironment(
            binaryURL: binaryURL,
            firmwareURL: URL(fileURLWithPath: firmwarePath),
            variableStoreTemplateURL: templateURL
        )
    }
}
