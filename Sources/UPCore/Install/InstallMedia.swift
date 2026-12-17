// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// 安装源盘缓存：把原版 Windows ISO 装到一块 12 GiB 的 NVMe 虚拟盘上，让
/// Windows Setup 从本地盘读取 `install.swm` 分卷，而不是从 USB 光驱慢慢读
/// `install.wim`（见 ADR-0019）。
///
/// 这块盘的布局是固定契约，NVRAM 模板里的 "Windows Setup" 启动项按它写死：
/// - 12 GiB，单分区从 LBA 2048 起、共 `partitionSectorCount` 扇区；
/// - 分区类型 Microsoft Basic Data，分区唯一 GUID 固定为 `partitionGUIDBytes`；
/// - FAT32 卷标 `WSWIN`；`install.wim` 用 wimlib 拆成 `install.swm` 分卷。
///
/// 缓存按 ISO 路径寻址，`meta.json` 记录 ISO 的大小与修改时间；ISO 变化时重建。
public struct InstallMediaCache: Sendable {
    public static let formatVersion = 1
    /// NVMe 设备序列号，出现在 QEMU 命令行与固件启动菜单里。
    public static let deviceSerial = "UPDSRC01"
    public static let mediaSizeBytes: UInt64 = 12 * 1024 * 1024 * 1024
    public static let sectorSizeBytes: UInt64 = 512
    public static let partitionStartLBA: UInt64 = 2048
    public static let partitionSectorCount: UInt64 = 0x17FF_000
    /// 22AAF656-EA50-4746-95F0-C54EA20ABA71 的 GPT（mixed-endian）字节。
    /// NVRAM 模板启动项的 `HD(1,GPT,...)` 依赖这个固定值，不能改。
    public static let partitionGUIDBytes: [UInt8] = [
        0x56, 0xF6, 0xAA, 0x22, 0x50, 0xEA, 0x46, 0x47,
        0x95, 0xF0, 0xC5, 0x4E, 0xA2, 0x0A, 0xBA, 0x71,
    ]
    /// EBD0A0A2-B9E5-4433-87C0-68B6B72699C7（Microsoft Basic Data）的 GPT 字节。
    public static let partitionTypeGUIDBytes: [UInt8] = [
        0xA2, 0xA0, 0xD0, 0xEB, 0xE5, 0xB9, 0x33, 0x44,
        0x87, 0xC0, 0x68, 0xB6, 0xB7, 0x26, 0x99, 0xC7,
    ]
    public static let volumeLabel = "WSWIN"
    /// wimlib split 的单个分卷上限（MiB），低于 FAT32 的 4 GiB 单文件上限。
    public static let swmPartSizeMiB = 3800
    public static let fileName = "install-media.raw"
    static let toolsHint = "生成安装源盘需要 wimlib 与 mtools，请先运行 brew install wimlib mtools。"

    public let rootURL: URL

    public init(rootURL: URL = AppPaths.installMediaCacheURL) {
        self.rootURL = rootURL
    }

    // MARK: - Lookup

    /// 缓存目录名：ISO 路径的 SHA-256 前 16 个十六进制字符。
    public func cacheKey(forISOAt isoURL: URL) -> String {
        let digest = SHA256.hash(data: Data(isoURL.standardizedFileURL.path.utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(16))
    }

    public func mediaURL(forISOAt isoURL: URL) -> URL {
        rootURL
            .appendingPathComponent(cacheKey(forISOAt: isoURL), isDirectory: true)
            .appendingPathComponent(Self.fileName)
    }

    /// 返回可用的安装源盘。ISO 还在原路径时要求大小与修改时间没变；
    /// ISO 已不存在时只认缓存本身，装好的虚拟机不依赖 ISO 是否还在。
    public func existingMedia(forISOAt isoURL: URL) -> URL? {
        let directory = mediaURL(forISOAt: isoURL).deletingLastPathComponent()
        let metaURL = directory.appendingPathComponent("meta.json")
        let media = mediaURL(forISOAt: isoURL)
        guard let metaData = try? Data(contentsOf: metaURL),
            let meta = try? Self.metaDecoder.decode(Metadata.self, from: metaData),
            meta.formatVersion == Self.formatVersion,
            FileManager.default.fileExists(atPath: media.path)
        else {
            return nil
        }
        if let current = try? Self.isoFingerprint(of: isoURL), !meta.matches(current) {
            return nil
        }
        return media
    }

    // MARK: - Build

    /// 返回安装源盘；缓存不存在或已过期时重新生成。生成需要宿主装有
    /// `wimlib` 与 `mtools`（Homebrew）。
    public func ensureMedia(
        forISOAt isoURL: URL,
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) throws -> URL {
        if let existing = existingMedia(forISOAt: isoURL) {
            progress("复用已缓存的安装源盘")
            return existing
        }

        let fileManager = FileManager.default
        let isoPath = isoURL.path
        guard fileManager.fileExists(atPath: isoPath) else {
            throw UPCoreError.invalidConfiguration("安装镜像不存在：\(isoPath)")
        }
        let fingerprint = try Self.isoFingerprint(of: isoURL)
        let wimlib = try Self.requireTool(
            "wimlib-imagex",
            candidates: ["/opt/homebrew/bin/wimlib-imagex", "/usr/local/bin/wimlib-imagex"]
        )
        let mcopy = try Self.requireTool(
            "mcopy",
            candidates: ["/opt/homebrew/bin/mcopy", "/usr/local/bin/mcopy"]
        )
        let hdiutil = "/usr/bin/hdiutil"
        let newfs = "/sbin/newfs_msdos"

        let destination = mediaURL(forISOAt: isoURL).deletingLastPathComponent()
        let building = rootURL.appendingPathComponent(".building-\(UUID().uuidString)", isDirectory: true)
        let media = building.appendingPathComponent(Self.fileName)
        let mount = building.appendingPathComponent("iso", isDirectory: true)
        let content = building.appendingPathComponent("content", isDirectory: true)

        do {
            try fileManager.createDirectory(at: mount, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: content, withIntermediateDirectories: true)
        } catch {
            throw UPCoreError.io("无法创建安装源盘工作目录：\(error.localizedDescription)")
        }
        defer {
            _ = try? Shell.run(hdiutil, ["detach", mount.path, "-force"])
            try? fileManager.removeItem(at: building)
        }

        progress("挂载安装镜像…")
        _ = try Shell.runChecked(
            hdiutil,
            ["attach", "-readonly", "-nobrowse", "-mountpoint", mount.path, isoPath],
            context: "挂载安装镜像"
        )

        progress("复制安装文件…")
        try Self.stageContent(from: mount, to: content)

        let installWIM = mount.appendingPathComponent("sources/install.wim")
        guard fileManager.fileExists(atPath: installWIM.path) else {
            throw UPCoreError.invalidConfiguration("安装镜像缺少 sources/install.wim")
        }

        progress("拆分 install.wim（约 40 秒）…")
        let stagedSources = content.appendingPathComponent("sources", isDirectory: true)
        let firstPart = stagedSources.appendingPathComponent("install.swm")
        _ = try Shell.runChecked(
            wimlib,
            ["split", installWIM.path, firstPart.path, "\(Self.swmPartSizeMiB)"],
            context: "拆分 install.wim"
        )
        guard fileManager.fileExists(atPath: firstPart.path) else {
            throw UPCoreError.io("拆分 install.wim 后没有生成 install.swm")
        }

        progress("创建安装源盘…")
        try Self.createDiskImage(at: media)

        progress("格式化安装源盘…")
        try Self.formatVolume(mediaURL: media, hdiutil: hdiutil, newfs: newfs)

        progress("写入安装文件（约 8 GB）…")
        try Self.copyContent(content, to: media, mcopy: mcopy)

        // 先卸载 ISO 并清掉暂存目录，缓存目录里只留源盘镜像与元数据。
        _ = try? Shell.run(hdiutil, ["detach", mount.path, "-force"])
        try? fileManager.removeItem(at: mount)
        try? fileManager.removeItem(at: content)

        let meta = Metadata(
            formatVersion: Self.formatVersion,
            isoPath: isoPath,
            isoSizeBytes: fingerprint.sizeBytes,
            isoModificationTime: fingerprint.modificationTime.timeIntervalSince1970,
            builtAt: Date()
        )
        do {
            try Self.metaEncoder.encode(meta).write(
                to: building.appendingPathComponent("meta.json"),
                options: .atomic
            )
            try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: building, to: destination)
        } catch {
            throw UPCoreError.io("无法保存安装源盘缓存：\(error.localizedDescription)")
        }

        progress("安装源盘就绪")
        return destination.appendingPathComponent(Self.fileName)
    }

    // MARK: - Metadata

    struct Fingerprint: Sendable, Equatable {
        let sizeBytes: UInt64
        let modificationTime: Date
    }

    struct Metadata: Codable, Sendable {
        let formatVersion: Int
        let isoPath: String
        let isoSizeBytes: UInt64
        let isoModificationTime: Double
        let builtAt: Date

        func matches(_ fingerprint: Fingerprint) -> Bool {
            isoSizeBytes == fingerprint.sizeBytes
                && abs(isoModificationTime - fingerprint.modificationTime.timeIntervalSince1970) < 1
        }
    }

    static let metaEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static let metaDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func isoFingerprint(of isoURL: URL) throws -> Fingerprint {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: isoURL.path)
            guard let size = attributes[.size] as? NSNumber,
                let modified = attributes[.modificationDate] as? Date
            else {
                throw UPCoreError.io("无法读取安装镜像信息：\(isoURL.path)")
            }
            return Fingerprint(sizeBytes: size.uint64Value, modificationTime: modified)
        } catch let error as UPCoreError {
            throw error
        } catch {
            throw UPCoreError.io("无法读取安装镜像信息：\(error.localizedDescription)")
        }
    }

    static func requireTool(_ name: String, candidates: [String]) throws -> String {
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return found
        }
        throw UPCoreError.invalidConfiguration("找不到 \(name)。\(toolsHint)")
    }

    // MARK: - Staging

    /// 把 ISO 内容复制到暂存目录，跳过 `sources/install.wim`（它会被拆成 SWM 分卷）。
    static func stageContent(from mount: URL, to content: URL) throws {
        let fileManager = FileManager.default
        do {
            let items = try fileManager.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
            guard !items.isEmpty else {
                throw UPCoreError.invalidConfiguration("安装镜像为空：\(mount.path)")
            }
            for item in items {
                let name = item.lastPathComponent
                if name == "sources" {
                    let target = content.appendingPathComponent("sources", isDirectory: true)
                    try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                    let children = try fileManager.contentsOfDirectory(at: item, includingPropertiesForKeys: nil)
                    for child in children where child.lastPathComponent.lowercased() != "install.wim" {
                        try fileManager.copyItem(at: child, to: target.appendingPathComponent(child.lastPathComponent))
                    }
                } else {
                    try fileManager.copyItem(at: item, to: content.appendingPathComponent(name))
                }
            }
        } catch let error as UPCoreError {
            throw error
        } catch {
            throw UPCoreError.io("复制安装文件失败：\(error.localizedDescription)")
        }
        // ISO 里的目录是只读的，复制后放开写权限，暂存目录才能清理。
        makeWritable(content)
    }

    static func makeWritable(_ root: URL) {
        let fileManager = FileManager.default
        _ = try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        guard let enumerator = fileManager.enumerator(at: root, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in enumerator {
            _ = try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
    }

    /// 用 mtools 把内容写入镜像的分区偏移处（无需挂载、无需 root）。
    static func copyContent(_ content: URL, to mediaURL: URL, mcopy: String) throws {
        let items: [String]
        do {
            items = try FileManager.default.contentsOfDirectory(at: content, includingPropertiesForKeys: nil)
                .map(\.path)
                .sorted()
        } catch {
            throw UPCoreError.io("无法读取暂存目录：\(error.localizedDescription)")
        }
        let target = "\(mediaURL.path)@@\(partitionStartLBA * sectorSizeBytes)"
        _ = try Shell.runChecked(
            mcopy,
            ["-i", target, "-s", "-o"] + items + ["::/"],
            context: "写入安装文件",
            environment: ["MTOOLS_SKIP_CHECK": "1"]
        )
    }

    // MARK: - Disk image

    /// 创建 12 GiB 稀疏镜像并写入 GPT：保护 MBR、主/备分区表与主/备 GPT 头。
    static func createDiskImage(at url: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.createFile(atPath: url.path, contents: nil) else {
            throw UPCoreError.io("无法创建安装源盘文件")
        }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: mediaSizeBytes)
            try writePartitionTable(to: handle)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch let error as UPCoreError {
            throw error
        } catch {
            throw UPCoreError.io("无法创建安装源盘：\(error.localizedDescription)")
        }
    }

    static func writePartitionTable(to handle: FileHandle) throws {
        let totalSectors = mediaSizeBytes / sectorSizeBytes
        let entries = partitionEntries()
        let entriesCRC = crc32(entries)
        let diskGUID: [UInt8] = withUnsafeBytes(of: UUID().uuid) { Array($0) }
        let primary = gptHeader(
            currentLBA: 1,
            backupLBA: totalSectors - 1,
            entriesLBA: 2,
            entriesCRC: entriesCRC,
            diskGUID: diskGUID,
            totalSectors: totalSectors
        )
        let backup = gptHeader(
            currentLBA: totalSectors - 1,
            backupLBA: 1,
            entriesLBA: totalSectors - 33,
            entriesCRC: entriesCRC,
            diskGUID: diskGUID,
            totalSectors: totalSectors
        )
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: protectiveMBR(totalSectors: totalSectors))
        try handle.seek(toOffset: sectorSizeBytes)
        try handle.write(contentsOf: primary)
        try handle.seek(toOffset: 2 * sectorSizeBytes)
        try handle.write(contentsOf: entries)
        try handle.seek(toOffset: (totalSectors - 33) * sectorSizeBytes)
        try handle.write(contentsOf: entries)
        try handle.seek(toOffset: (totalSectors - 1) * sectorSizeBytes)
        try handle.write(contentsOf: backup)
    }

    static func protectiveMBR(totalSectors: UInt64) -> Data {
        var mbr = Data(repeating: 0, count: Int(sectorSizeBytes))
        mbr[446] = 0x00
        mbr[446 + 4] = 0xEE
        mbr.replaceSubrange(446 + 8..<446 + 12, with: littleEndian(UInt32(1)))
        let count = UInt32(min(totalSectors - 1, UInt64(UInt32.max)))
        mbr.replaceSubrange(446 + 12..<446 + 16, with: littleEndian(count))
        mbr[510] = 0x55
        mbr[511] = 0xAA
        return mbr
    }

    /// 128 个 128 字节的分区项，只有第 1 个非空。
    static func partitionEntries() -> Data {
        var entries = Data(repeating: 0, count: 128 * 128)
        var entry = Data()
        entry.append(contentsOf: partitionTypeGUIDBytes)
        entry.append(contentsOf: partitionGUIDBytes)
        entry.append(littleEndian(partitionStartLBA))
        entry.append(littleEndian(partitionStartLBA + partitionSectorCount - 1))
        entry.append(littleEndian(UInt64(0)))
        var name = Data()
        for unit in volumeLabel.utf16 {
            name.append(littleEndian(unit))
        }
        name.append(Data(repeating: 0, count: 72 - name.count))
        entry.append(name)
        precondition(entry.count == 128)
        entries.replaceSubrange(0..<128, with: entry)
        return entries
    }

    static func gptHeader(
        currentLBA: UInt64,
        backupLBA: UInt64,
        entriesLBA: UInt64,
        entriesCRC: UInt32,
        diskGUID: [UInt8],
        totalSectors: UInt64
    ) -> Data {
        var header = Data()
        header.append(contentsOf: Array("EFI PART".utf8))
        header.append(littleEndian(UInt32(0x0001_0000)))
        header.append(littleEndian(UInt32(92)))
        header.append(littleEndian(UInt32(0)))
        header.append(littleEndian(UInt32(0)))
        header.append(littleEndian(currentLBA))
        header.append(littleEndian(backupLBA))
        header.append(littleEndian(UInt64(34)))
        header.append(littleEndian(totalSectors - 34))
        header.append(contentsOf: diskGUID)
        header.append(littleEndian(entriesLBA))
        header.append(littleEndian(UInt32(128)))
        header.append(littleEndian(UInt32(128)))
        header.append(littleEndian(entriesCRC))
        precondition(header.count == 92)
        header.replaceSubrange(16..<20, with: littleEndian(crc32(header)))
        return header
    }

    static func littleEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        var little = value.littleEndian
        return withUnsafeBytes(of: &little) { Data($0) }
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    // MARK: - Formatting

    /// 把镜像附加为块设备，用系统自带的 `newfs_msdos` 格式化分区为 FAT32，再卸载。
    static func formatVolume(mediaURL: URL, hdiutil: String, newfs: String) throws {
        let attach = try Shell.runChecked(
            hdiutil,
            [
                "attach", "-nomount", "-imagekey", "diskimage-class=CRawDiskImage", "-plist",
                mediaURL.path,
            ],
            context: "附加安装源盘"
        )
        guard let device = partitionDevice(fromAttachPlist: Data(attach.stdout.utf8)) else {
            throw UPCoreError.io("附加安装源盘后找不到分区设备：\(attach.stdout)")
        }
        let whole = device.replacingOccurrences(of: "s[0-9]+$", with: "", options: .regularExpression)
        defer {
            _ = try? Shell.run(hdiutil, ["detach", whole, "-force"])
        }
        _ = try Shell.runChecked(
            newfs,
            ["-F", "32", "-v", volumeLabel, device],
            context: "格式化安装源盘"
        )
    }

    /// 从 `hdiutil attach -plist` 的输出里取分区设备节点（`/dev/diskN s M`）。
    static func partitionDevice(fromAttachPlist data: Data) -> String? {
        guard
            let plist = try? PropertyListSerialization.propertyList(
                from: data,
                options: [],
                format: nil
            ) as? [String: Any],
            let entities = plist["system-entities"] as? [[String: Any]]
        else {
            return nil
        }
        let devices = entities.compactMap { $0["dev-entry"] as? String }
        return devices.first { $0.range(of: "s[0-9]+$", options: .regularExpression) != nil }
    }
}
