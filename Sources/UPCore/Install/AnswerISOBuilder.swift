// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Builds the small secondary ISO that Windows Setup reads automatically:
/// `autounattend.xml` plus the virtio storage drivers needed to see the disk.
public struct AnswerISOBuilder: Sendable {
    /// Driver families copied into the answer ISO. The storage drivers are
    /// required during Setup; `viogpudo` is staged by the U Tools installer and
    /// bound on the boot after that.
    static let driverFamilies = ["viostor", "vioscsi", "viogpudo", "netkvm"]

    public let virtioWinISO: URL
    public let toolsPayload: URL?

    public init(virtioWinISO: URL, toolsPayload: URL? = nil) {
        self.virtioWinISO = virtioWinISO
        self.toolsPayload = toolsPayload
    }

    public func build(for configuration: VMConfiguration, at destination: URL) throws {
        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory
            .appendingPathComponent("UAnswer-\(UUID().uuidString)", isDirectory: true)
        let mountPoint = work.appendingPathComponent("virtio", isDirectory: true)
        let content = work.appendingPathComponent("content", isDirectory: true)

        defer {
            _ = try? Shell.run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-force"])
            try? fileManager.removeItem(at: work)
        }

        do {
            try fileManager.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            try fileManager.createDirectory(
                at: content.appendingPathComponent("drivers", isDirectory: true),
                withIntermediateDirectories: true
            )
        } catch {
            throw UPCoreError.io("无法创建应答文件工作目录：\(error.localizedDescription)")
        }

        _ = try Shell.runChecked(
            "/usr/bin/hdiutil",
            ["attach", "-readonly", "-nobrowse", "-mountpoint", mountPoint.path, virtioWinISO.path],
            context: "挂载 virtio-win"
        )

        var copiedFamilies: [String] = []
        for family in Self.driverFamilies {
            let source =
                mountPoint
                .appendingPathComponent(family, isDirectory: true)
                .appendingPathComponent("w11", isDirectory: true)
                .appendingPathComponent("ARM64", isDirectory: true)
            guard fileManager.fileExists(atPath: source.path) else {
                Log.guest.warning("virtio-win 缺少 \(family, privacy: .public)/w11/ARM64")
                continue
            }
            let target =
                content
                .appendingPathComponent("drivers", isDirectory: true)
                .appendingPathComponent(family, isDirectory: true)
                .appendingPathComponent("w11", isDirectory: true)
                .appendingPathComponent("ARM64", isDirectory: true)
            do {
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try fileManager.copyItem(at: source, to: target)
                copiedFamilies.append(family)
            } catch {
                throw UPCoreError.io("复制 \(family) 驱动失败：\(error.localizedDescription)")
            }
        }

        guard !copiedFamilies.isEmpty else {
            throw UPCoreError.io("virtio-win 中没有找到 ARM64 存储驱动，无法自动加载磁盘驱动。")
        }

        if let toolsPayload, fileManager.fileExists(atPath: toolsPayload.path) {
            let destination = content.appendingPathComponent("utools", isDirectory: true)
            do {
                try fileManager.copyItem(at: toolsPayload, to: destination)
                Log.guest.info("answer.iso 已内置 U Tools 安装载荷")
            } catch {
                throw UPCoreError.io("复制 U Tools 载荷失败：\(error.localizedDescription)")
            }
        } else {
            Log.guest.warning("没有 U Tools 载荷，answer.iso 只包含 Windows Setup 应答文件")
        }

        let xml = AnswerTemplate.render(configuration: configuration, driverFamilies: copiedFamilies)
        do {
            try Data(xml.utf8).write(to: content.appendingPathComponent("autounattend.xml"))
        } catch {
            throw UPCoreError.io("无法写入 autounattend.xml：\(error.localizedDescription)")
        }

        let stagedISO = work.appendingPathComponent("answer")
        _ = try Shell.runChecked(
            "/usr/bin/hdiutil",
            [
                "makehybrid", "-quiet", "-iso", "-joliet",
                "-default-volume-name", "UANSWER",
                "-o", stagedISO.path,
                content.path,
            ],
            context: "生成 answer.iso"
        )

        let produced = stagedISO.appendingPathExtension("iso")
        guard fileManager.fileExists(atPath: produced.path) else {
            throw UPCoreError.io("answer.iso 生成失败：找不到产物。")
        }

        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: produced, to: destination)
        } catch {
            throw UPCoreError.io("无法保存 answer.iso：\(error.localizedDescription)")
        }

        Log.bundle.info("Built answer.iso with drivers: \(copiedFamilies.joined(separator: ", "), privacy: .public)")
    }
}
