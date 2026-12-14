// SPDX-License-Identifier: Apache-2.0

import Foundation
import Virtualization

extension VMBundle {
    public var machineIdentifierURL: URL {
        url.appendingPathComponent("machine-id")
    }

    /// Stable identifier for the virtual hardware. Windows treats a changed
    /// identifier as a new machine, so it must survive reboots.
    public func ensureMachineIdentifier() throws -> VZGenericMachineIdentifier {
        if let data = try? Data(contentsOf: machineIdentifierURL),
            let identifier = VZGenericMachineIdentifier(dataRepresentation: data)
        {
            return identifier
        }

        let identifier = VZGenericMachineIdentifier()
        do {
            try identifier.dataRepresentation.write(to: machineIdentifierURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: machineIdentifierURL.path
            )
            return identifier
        } catch {
            throw UPCoreError.io("无法保存 machine-id：\(error.localizedDescription)")
        }
    }

    /// Creates the EFI variable store on first boot and reuses it afterwards.
    public func ensureEFIVariableStore() throws -> VZEFIVariableStore {
        if FileManager.default.fileExists(atPath: nvramURL.path) {
            return VZEFIVariableStore(url: nvramURL)
        }
        do {
            return try VZEFIVariableStore(creatingVariableStoreAt: nvramURL)
        } catch {
            throw UPCoreError.io("无法创建 NVRAM：\(error.localizedDescription)")
        }
    }

    /// Creates a thin-provisioned ASIF disk image with no filesystem.
    public func createDiskImage(sizeBytes: UInt64) throws {
        guard !FileManager.default.fileExists(atPath: diskURL.path) else { return }
        let result = try Shell.run(
            "/usr/sbin/diskutil",
            [
                "image", "create", "blank",
                "--format", "ASIF",
                "--size", "\(sizeBytes)",
                "--fs", "None",
                diskURL.path,
            ])
        guard result.status == 0, FileManager.default.fileExists(atPath: diskURL.path) else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw UPCoreError.io("无法创建 ASIF 磁盘：\(detail)")
        }
        Log.bundle.info("Created ASIF disk at \(self.diskURL.path, privacy: .public)")
    }
}
