// SPDX-License-Identifier: Apache-2.0

import Foundation

extension VMBundle {
    /// Creates a sparse raw disk. QEMU cannot read ASIF, so the QEMU backend
    /// uses a plain file; APFS keeps it sparse.
    public func createRawDisk(at url: URL, sizeBytes: UInt64) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw UPCoreError.io("无法创建磁盘文件")
        }
        do {
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: sizeBytes)
            try handle.close()
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: url.path
            )
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw UPCoreError.io("无法创建磁盘：\(error.localizedDescription)")
        }
    }

    /// Expands the pinned NVRAM template. The template's first boot entry
    /// ("Windows Setup") points at the NVMe install source disk; without it
    /// Apple's EDK2 build falls back to the UEFI shell instead of starting
    /// Setup.
    public func installNVRAMTemplate(from templateURL: URL, at nvramURL: URL) throws {
        guard !FileManager.default.fileExists(atPath: nvramURL.path) else { return }
        guard FileManager.default.createFile(atPath: nvramURL.path, contents: nil) else {
            throw UPCoreError.io("无法创建 NVRAM")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-dc"]
        do {
            process.standardInput = try FileHandle(forReadingFrom: templateURL)
            process.standardOutput = try FileHandle(forWritingTo: nvramURL)
            try process.run()
            process.waitUntilExit()
        } catch {
            try? FileManager.default.removeItem(at: nvramURL)
            throw UPCoreError.io("无法展开 NVRAM 模板：\(error.localizedDescription)")
        }
        guard process.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: nvramURL)
            throw UPCoreError.io("NVRAM 模板解压失败（\(process.terminationStatus)）")
        }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: nvramURL.path
        )
    }
}
