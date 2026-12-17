// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Everything the wizard and `upd create` need to create a virtual machine.
public struct VMCreateRequest: Sendable {
    public var name: String
    public var isoPath: String
    public var cpuCount: Int
    public var memorySizeBytes: UInt64
    public var diskSizeBytes: UInt64
    public var sharedFolders: [VMConfiguration.SharedFolder]
    public var virtioWinISO: URL

    public init(
        name: String,
        isoPath: String,
        cpuCount: Int = 8,
        memorySizeBytes: UInt64 = 8 * 1024 * 1024 * 1024,
        diskSizeBytes: UInt64 = 64 * 1024 * 1024 * 1024,
        sharedFolders: [VMConfiguration.SharedFolder] = [],
        virtioWinISO: URL
    ) {
        self.name = name
        self.isoPath = isoPath
        self.cpuCount = cpuCount
        self.memorySizeBytes = memorySizeBytes
        self.diskSizeBytes = diskSizeBytes
        self.sharedFolders = sharedFolders
        self.virtioWinISO = virtioWinISO
    }
}

/// Creates the on-disk bundle: configuration, raw disk, UEFI NVRAM and answer
/// ISO. It does not start a hypervisor, so creation also works from `upd`.
public struct VMCreator {
    public let library: VMLibrary
    public let components: ComponentStore

    public init(library: VMLibrary = VMLibrary(), components: ComponentStore = ComponentStore()) {
        self.library = library
        self.components = components
    }

    @MainActor
    public func create(
        _ request: VMCreateRequest,
        progress: @escaping @MainActor (String) -> Void = { _ in }
    ) async throws -> VMBundle {
        progress("检查安装镜像…")
        let isoURL = URL(fileURLWithPath: request.isoPath)
        guard FileManager.default.fileExists(atPath: isoURL.path) else {
            throw UPCoreError.invalidConfiguration("安装镜像不存在：\(request.isoPath)")
        }
        guard FileManager.default.fileExists(atPath: request.virtioWinISO.path) else {
            throw UPCoreError.invalidConfiguration("virtio-win 驱动镜像不存在：\(request.virtioWinISO.path)")
        }
        let qemu = try QEMUEnvironment.detect()

        var folders = request.sharedFolders
        if folders.isEmpty {
            let defaultFolder = AppPaths.defaultSharedFolderURL
            try? FileManager.default.createDirectory(
                at: defaultFolder,
                withIntermediateDirectories: true
            )
            folders = [
                VMConfiguration.SharedFolder(
                    path: defaultFolder.path,
                    readOnly: false,
                    tag: "share1"
                )
            ]
        }

        let existingFolders = folders.filter { folder in
            let exists = FileManager.default.fileExists(atPath: folder.path)
            if !exists {
                Log.core.warning("共享目录不存在，创建时跳过：\(folder.path, privacy: .public)")
            }
            return exists
        }

        var configuration = VMConfiguration(name: request.name)
        configuration.resources.cpuCount = request.cpuCount
        configuration.resources.memorySizeBytes = request.memorySizeBytes
        configuration.storage.diskSizeBytes = request.diskSizeBytes
        configuration.storage.diskImage = "disk.raw"
        configuration.boot.variableStore = "NVRAM.fd"
        configuration.sharedFolders = existingFolders
        configuration.install.isoPath = request.isoPath
        try configuration.validate()

        progress("创建虚拟机包…")
        let bundle = try VMBundle.create(configuration: configuration, in: library.rootURL)

        do {
            progress(
                "创建磁盘（\(ByteCountFormatter.string(fromByteCount: Int64(request.diskSizeBytes), countStyle: .file))）…"
            )
            let diskURL = bundle.url.appendingPathComponent(configuration.storage.diskImage)
            let nvramURL = bundle.url.appendingPathComponent(configuration.boot.variableStore)
            try await Task.detached(priority: .userInitiated) {
                try bundle.createRawDisk(at: diskURL, sizeBytes: request.diskSizeBytes)
            }.value

            progress("准备 UEFI 固件变量…")
            try await Task.detached(priority: .userInitiated) {
                try bundle.installNVRAMTemplate(
                    from: qemu.variableStoreTemplateURL,
                    at: nvramURL
                )
            }.value

            progress("生成安装应答文件与驱动光盘…")
            let virtioWinISO = request.virtioWinISO
            let toolsPayload = components.existingToolsPayload()
            let answerISOURL = bundle.answerISOURL
            try await Task.detached(priority: .userInitiated) {
                try AnswerISOBuilder(virtioWinISO: virtioWinISO, toolsPayload: toolsPayload)
                    .build(for: configuration, at: answerISOURL)
            }.value

            // 安装源盘只生成一次，缓存在应用支持目录里供所有虚拟机复用。
            let mediaCache = InstallMediaCache()
            let report: @Sendable (String) -> Void = { message in
                Task { @MainActor in
                    progress(message)
                }
            }
            try await Task.detached(priority: .userInitiated) {
                _ = try mediaCache.ensureMedia(forISOAt: isoURL, progress: report)
            }.value

            progress("完成")
            return bundle
        } catch {
            try? FileManager.default.removeItem(at: bundle.url)
            throw error
        }
    }
}
