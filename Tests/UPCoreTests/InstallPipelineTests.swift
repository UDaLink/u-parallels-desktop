// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import UPCore

@Suite("安装源盘与安装管线")
struct InstallPipelineTests {
    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("UPCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - AnswerTemplate

    @Test("应答文件的磁盘编号指向 virtio 目标盘（磁盘 1）")
    func answerTemplateTargetsDiskOne() {
        let configuration = VMConfiguration(name: "Windows 11")
        let xml = AnswerTemplate.render(configuration: configuration, driverFamilies: ["viostor"])
        #expect(xml.components(separatedBy: "<DiskID>1</DiskID>").count - 1 == 2)
        #expect(!xml.contains("<DiskID>0</DiskID>"))
        #expect(
            xml.contains("<DiskID>1</DiskID>\n                            <PartitionID>3</PartitionID>")
                || xml.contains("<DiskID>1</DiskID>"))
    }

    // MARK: - Install media layout

    @Test("安装源盘的 GPT 布局符合 NVRAM 模板写死的启动路径")
    func partitionTableMatchesTemplateContract() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = directory.appendingPathComponent(InstallMediaCache.fileName)

        try InstallMediaCache.createDiskImage(at: imageURL)

        let handle = try FileHandle(forReadingFrom: imageURL)
        defer { try? handle.close() }
        let totalSectors = InstallMediaCache.mediaSizeBytes / InstallMediaCache.sectorSizeBytes
        #expect(totalSectors == 25_165_824)

        // 保护 MBR
        let mbr = try handle.read(upToCount: 512) ?? Data()
        #expect(mbr[510] == 0x55 && mbr[511] == 0xAA)
        #expect(mbr[446 + 4] == 0xEE)
        #expect(Self.uint32(mbr, 446 + 8) == 1)
        #expect(Self.uint32(mbr, 446 + 12) == UInt32(totalSectors - 1))

        // 主 GPT 头
        try handle.seek(toOffset: InstallMediaCache.sectorSizeBytes)
        let primary = try handle.read(upToCount: 92) ?? Data()
        #expect(String(decoding: primary[0..<8], as: UTF8.self) == "EFI PART")
        #expect(Self.uint32(primary, 8) == 0x0001_0000)
        #expect(Self.uint32(primary, 12) == 92)
        #expect(Self.uint64(primary, 24) == 1)
        #expect(Self.uint64(primary, 32) == totalSectors - 1)
        #expect(Self.uint64(primary, 40) == 34)
        #expect(Self.uint64(primary, 48) == totalSectors - 34)
        #expect(Self.uint64(primary, 72) == 2)
        #expect(Self.uint32(primary, 80) == 128)
        #expect(Self.uint32(primary, 84) == 128)
        #expect(Self.headerCRC(primary) == Self.uint32(primary, 16))

        // 分区项：固定 GUID 与扇区范围
        try handle.seek(toOffset: 2 * InstallMediaCache.sectorSizeBytes)
        let entries = try handle.read(upToCount: 128 * 128) ?? Data()
        #expect(Self.uint32(primary, 88) == InstallMediaCache.crc32(entries))
        let entry = entries.prefix(128)
        #expect(Array(entry[0..<16]) == InstallMediaCache.partitionTypeGUIDBytes)
        #expect(Array(entry[16..<32]) == InstallMediaCache.partitionGUIDBytes)
        #expect(Self.uint64(Data(entry), 32) == InstallMediaCache.partitionStartLBA)
        #expect(
            Self.uint64(Data(entry), 40) == InstallMediaCache.partitionStartLBA + InstallMediaCache.partitionSectorCount
                - 1)
        let nameBytes = Array(entry[56..<66])
        var nameUnits: [UInt16] = []
        for index in stride(from: 0, to: nameBytes.count, by: 2) {
            nameUnits.append(UInt16(nameBytes[index]) | UInt16(nameBytes[index + 1]) << 8)
        }
        let name = String(decoding: nameUnits, as: UTF16.self)
        #expect(name == InstallMediaCache.volumeLabel)

        // 备份 GPT 头与备份分区项
        try handle.seek(toOffset: (totalSectors - 33) * InstallMediaCache.sectorSizeBytes)
        let backupEntries = try handle.read(upToCount: 128 * 128) ?? Data()
        #expect(backupEntries == entries)
        try handle.seek(toOffset: (totalSectors - 1) * InstallMediaCache.sectorSizeBytes)
        let backup = try handle.read(upToCount: 92) ?? Data()
        #expect(String(decoding: backup[0..<8], as: UTF8.self) == "EFI PART")
        #expect(Self.uint64(backup, 24) == totalSectors - 1)
        #expect(Self.uint64(backup, 32) == 1)
        #expect(Self.uint64(backup, 72) == totalSectors - 33)
        #expect(Self.headerCRC(backup) == Self.uint32(backup, 16))
    }

    @Test("缓存按 ISO 路径寻址，ISO 变化后缓存失效")
    func mediaCacheInvalidatesWhenISODiffers() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = InstallMediaCache(rootURL: directory.appendingPathComponent("cache", isDirectory: true))
        let isoURL = directory.appendingPathComponent("win.iso")
        try Data("iso".utf8).write(to: isoURL)

        #expect(cache.existingMedia(forISOAt: isoURL) == nil)
        #expect(cache.cacheKey(forISOAt: isoURL).count == 16)
        #expect(
            cache.cacheKey(forISOAt: isoURL)
                != cache.cacheKey(forISOAt: URL(fileURLWithPath: directory.appendingPathComponent("other.iso").path))
        )

        // 伪造一份与当前 ISO 匹配的缓存
        let mediaURL = cache.mediaURL(forISOAt: isoURL)
        let cacheDirectory = mediaURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try Data().write(to: mediaURL)
        let fingerprint = try InstallMediaCache.isoFingerprint(of: isoURL)
        let meta = InstallMediaCache.Metadata(
            formatVersion: InstallMediaCache.formatVersion,
            isoPath: isoURL.path,
            isoSizeBytes: fingerprint.sizeBytes,
            isoModificationTime: fingerprint.modificationTime.timeIntervalSince1970,
            builtAt: Date()
        )
        try InstallMediaCache.metaEncoder.encode(meta)
            .write(to: cacheDirectory.appendingPathComponent("meta.json"))
        #expect(cache.existingMedia(forISOAt: isoURL) == mediaURL)

        // ISO 体积变化后缓存作废
        try Data("iso-changed".utf8).write(to: isoURL)
        #expect(cache.existingMedia(forISOAt: isoURL) == nil)

        // ISO 已删除时不依赖它：缓存本身仍可用
        try FileManager.default.removeItem(at: isoURL)
        #expect(cache.existingMedia(forISOAt: isoURL) == mediaURL)
    }

    // MARK: - QEMUCommand

    private func makeQEMUCommandFixture(
        completed: Bool
    ) throws -> (
        bundleURL: URL, configuration: VMConfiguration, environment: QEMUEnvironment, cache: InstallMediaCache,
        isoURL: URL
    ) {
        let directory = try makeTemporaryDirectory()
        let bundleURL = directory.appendingPathComponent("Test.upvm", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        try Data("disk".utf8).write(to: bundleURL.appendingPathComponent("disk.raw"))
        try Data("nvram".utf8).write(to: bundleURL.appendingPathComponent("nvram.fd"))
        try Data("answer".utf8).write(to: bundleURL.appendingPathComponent("answer.iso"))

        let isoURL = directory.appendingPathComponent("win.iso")
        try Data("iso".utf8).write(to: isoURL)
        let cache = InstallMediaCache(rootURL: directory.appendingPathComponent("cache", isDirectory: true))
        let mediaURL = cache.mediaURL(forISOAt: isoURL)
        try FileManager.default.createDirectory(
            at: mediaURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data().write(to: mediaURL)
        let fingerprint = try InstallMediaCache.isoFingerprint(of: isoURL)
        let meta = InstallMediaCache.Metadata(
            formatVersion: InstallMediaCache.formatVersion,
            isoPath: isoURL.path,
            isoSizeBytes: fingerprint.sizeBytes,
            isoModificationTime: fingerprint.modificationTime.timeIntervalSince1970,
            builtAt: Date()
        )
        try InstallMediaCache.metaEncoder.encode(meta)
            .write(to: mediaURL.deletingLastPathComponent().appendingPathComponent("meta.json"))

        var configuration = VMConfiguration(name: "Test")
        configuration.storage.diskImage = "disk.raw"
        configuration.boot.variableStore = "nvram.fd"
        configuration.install.isoPath = isoURL.path
        configuration.install.completed = completed

        let environment = QEMUEnvironment(
            binaryURL: URL(fileURLWithPath: "/usr/bin/true"),
            firmwareURL: directory.appendingPathComponent("code.fd"),
            variableStoreTemplateURL: directory.appendingPathComponent("vars.fd.gz")
        )
        return (bundleURL, configuration, environment, cache, isoURL)
    }

    @Test("安装期用 NVMe 安装源盘，不再挂载原版 ISO 光驱")
    func installModeUsesNVMeSource() throws {
        let fixture = try makeQEMUCommandFixture(completed: false)
        defer { try? FileManager.default.removeItem(at: fixture.bundleURL.deletingLastPathComponent()) }
        let bundle = VMBundle(url: fixture.bundleURL)

        let arguments = try QEMUCommand.arguments(
            configuration: fixture.configuration,
            bundle: bundle,
            environment: fixture.environment,
            runtimeDirectory: fixture.bundleURL,
            vncSocketURL: nil,
            mediaCache: fixture.cache
        )

        let joined = arguments.joined(separator: " ")
        #expect(joined.contains("-device nvme,drive=src0,serial=UPDSRC01,addr=0x5"))
        #expect(joined.contains("id=src0,format=raw,readonly=on"))
        #expect(joined.contains(fixture.cache.mediaURL(forISOAt: fixture.isoURL).path))
        #expect(!joined.contains(fixture.isoURL.path))
        #expect(!joined.contains("id=cd0"))
        #expect(joined.contains("usb-storage,drive=ans0"))
        #expect(joined.contains("qemu-xhci,id=xhci,addr=0x3"))
        #expect(joined.contains("virtio-blk-pci,drive=disk0,addr=0x1"))
    }

    @Test("安装完成后不再挂载安装源盘、应答光盘与 U Tools 光盘")
    func completedModeOmitsInstallMedia() throws {
        let fixture = try makeQEMUCommandFixture(completed: true)
        defer { try? FileManager.default.removeItem(at: fixture.bundleURL.deletingLastPathComponent()) }
        let bundle = VMBundle(url: fixture.bundleURL)

        let arguments = try QEMUCommand.arguments(
            configuration: fixture.configuration,
            bundle: bundle,
            environment: fixture.environment,
            runtimeDirectory: fixture.bundleURL,
            vncSocketURL: nil,
            mediaCache: fixture.cache
        )

        let joined = arguments.joined(separator: " ")
        #expect(!joined.contains("src0"))
        #expect(!joined.contains("ans0"))
        #expect(!joined.contains("tools0"))
        #expect(joined.contains("virtio-blk-pci,drive=disk0,addr=0x1"))
        #expect(joined.contains("qemu-xhci,id=xhci,addr=0x3"))
        #expect(joined.contains("usb-kbd"))
    }

    @Test("安装期缺少安装源盘缓存时给出明确错误")
    func installModeRequiresMediaCache() throws {
        let fixture = try makeQEMUCommandFixture(completed: false)
        defer { try? FileManager.default.removeItem(at: fixture.bundleURL.deletingLastPathComponent()) }
        let emptyCache = InstallMediaCache(
            rootURL: fixture.bundleURL.deletingLastPathComponent().appendingPathComponent("empty-cache")
        )
        let bundle = VMBundle(url: fixture.bundleURL)

        #expect(throws: UPCoreError.self) {
            _ = try QEMUCommand.arguments(
                configuration: fixture.configuration,
                bundle: bundle,
                environment: fixture.environment,
                runtimeDirectory: fixture.bundleURL,
                vncSocketURL: nil,
                mediaCache: emptyCache
            )
        }
    }

    // MARK: - Helpers

    private static func uint32(_ data: Data, _ offset: Int) -> UInt32 {
        var value: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &value) { data.copyBytes(to: $0, from: offset..<(offset + 4)) }
        return UInt32(littleEndian: value)
    }

    private static func uint64(_ data: Data, _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &value) { data.copyBytes(to: $0, from: offset..<(offset + 8)) }
        return UInt64(littleEndian: value)
    }

    /// 把 CRC 字段清零后重算，和头部里存的 CRC 比对。
    private static func headerCRC(_ header: Data) -> UInt32 {
        var bytes = Array(header[0..<92])
        for index in 16..<20 {
            bytes[index] = 0
        }
        return InstallMediaCache.crc32(Data(bytes))
    }
}
