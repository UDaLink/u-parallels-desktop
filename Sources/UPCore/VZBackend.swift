// SPDX-License-Identifier: Apache-2.0

import Foundation
import Virtualization

/// Apple Virtualization.framework backend.
@MainActor
public final class VZBackend: NSObject, VirtualizationBackend {
    public let kind: BackendKind = .virtualizationFramework
    public private(set) var state: VMState = .stopped
    public private(set) var virtualMachine: VZVirtualMachine?

    /// Entitlement required to create a `VZVirtualMachine`.
    public static let requiredEntitlement = "com.apple.security.virtualization"

    private weak var delegate: (any BackendDelegate)?
    private var bundle: VMBundle?

    public override init() {
        super.init()
    }

    // MARK: - Lifecycle

    public func validate(_ configuration: VMConfiguration) throws {
        try configuration.validate()
    }

    public func start(
        configuration: VMConfiguration,
        bundle: VMBundle,
        delegate: any BackendDelegate
    ) async throws {
        guard state == .stopped || state == .error else {
            throw UPCoreError.invalidConfiguration("虚拟机当前状态为“\(state.displayName)”，无法启动")
        }
        try configuration.validate()
        guard FileManager.default.fileExists(atPath: bundle.diskURL.path) else {
            throw UPCoreError.invalidConfiguration("磁盘镜像不存在：\(bundle.diskURL.lastPathComponent)")
        }

        self.delegate = delegate
        self.bundle = bundle
        transition(to: .starting)

        do {
            let vzConfiguration = try makeConfiguration(configuration, bundle: bundle)
            try vzConfiguration.validate()

            let machine = VZVirtualMachine(configuration: vzConfiguration)
            machine.delegate = self
            virtualMachine = machine

            try await machine.start()
            transition(to: .running)
        } catch {
            transition(to: .error)
            delegate.backend(self, didFail: error)
            throw error
        }
    }

    public func stop(force: Bool) async throws {
        guard let machine = virtualMachine else {
            transition(to: .stopped)
            return
        }
        guard state != .stopped, state != .stopping else { return }

        transition(to: .stopping)
        if force || !machine.canRequestStop {
            try await machine.stop()
            transition(to: .stopped)
            return
        }

        do {
            try machine.requestStop()
        } catch {
            try await machine.stop()
            transition(to: .stopped)
        }
    }

    public func pause() async throws {
        guard let machine = virtualMachine, state == .running else {
            throw UPCoreError.invalidConfiguration("只有运行中的虚拟机可以暂停")
        }
        try await machine.pause()
        transition(to: .paused)
    }

    public func resume() async throws {
        guard let machine = virtualMachine, state == .paused else {
            throw UPCoreError.invalidConfiguration("只有已暂停的虚拟机可以恢复")
        }
        try await machine.resume()
        transition(to: .running)
    }

    // MARK: - Device graph

    private func makeConfiguration(
        _ configuration: VMConfiguration,
        bundle: VMBundle
    ) throws -> VZVirtualMachineConfiguration {
        let vzConfiguration = VZVirtualMachineConfiguration()
        vzConfiguration.cpuCount = configuration.resources.cpuCount
        vzConfiguration.memorySize = configuration.resources.memorySizeBytes

        let platform = VZGenericPlatformConfiguration()
        platform.machineIdentifier = try bundle.ensureMachineIdentifier()
        vzConfiguration.platform = platform

        let bootLoader = VZEFIBootLoader()
        bootLoader.variableStore = try bundle.ensureEFIVariableStore()
        vzConfiguration.bootLoader = bootLoader

        vzConfiguration.storageDevices = try makeStorageDevices(configuration, bundle: bundle)

        let graphics = VZVirtioGraphicsDeviceConfiguration()
        graphics.scanouts = [
            VZVirtioGraphicsScanoutConfiguration(
                widthInPixels: configuration.display.width,
                heightInPixels: configuration.display.height
            )
        ]
        vzConfiguration.graphicsDevices = [graphics]

        let network = VZVirtioNetworkDeviceConfiguration()
        network.attachment = VZNATNetworkDeviceAttachment()
        vzConfiguration.networkDevices = [network]

        if configuration.audio.playback {
            let sound = VZVirtioSoundDeviceConfiguration()
            sound.streams = [VZVirtioSoundDeviceOutputStreamConfiguration()]
            vzConfiguration.audioDevices = [sound]
        }

        vzConfiguration.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        vzConfiguration.memoryBalloonDevices = [VZVirtioTraditionalMemoryBalloonDeviceConfiguration()]
        vzConfiguration.keyboards = [VZUSBKeyboardConfiguration()]
        vzConfiguration.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        vzConfiguration.socketDevices = [VZVirtioSocketDeviceConfiguration()]
        vzConfiguration.directorySharingDevices = makeDirectorySharingDevices(configuration)

        return vzConfiguration
    }

    private func makeStorageDevices(
        _ configuration: VMConfiguration,
        bundle: VMBundle
    ) throws -> [VZStorageDeviceConfiguration] {
        let diskAttachment = try VZDiskImageStorageDeviceAttachment(url: bundle.diskURL, readOnly: false)
        var devices: [VZStorageDeviceConfiguration] = [
            VZVirtioBlockDeviceConfiguration(attachment: diskAttachment)
        ]

        guard !configuration.install.completed else { return devices }

        if let isoPath = configuration.install.isoPath {
            let isoURL = URL(fileURLWithPath: isoPath)
            if FileManager.default.fileExists(atPath: isoURL.path) {
                let attachment = try VZDiskImageStorageDeviceAttachment(url: isoURL, readOnly: true)
                devices.append(VZUSBMassStorageDeviceConfiguration(attachment: attachment))
            } else {
                Log.backend.error("安装镜像不存在：\(isoPath, privacy: .public)")
            }
        }

        if FileManager.default.fileExists(atPath: bundle.answerISOURL.path) {
            let attachment = try VZDiskImageStorageDeviceAttachment(url: bundle.answerISOURL, readOnly: true)
            devices.append(VZUSBMassStorageDeviceConfiguration(attachment: attachment))
        }

        return devices
    }

    private func makeDirectorySharingDevices(
        _ configuration: VMConfiguration
    ) -> [VZDirectorySharingDeviceConfiguration] {
        configuration.sharedFolders.compactMap { folder in
            guard FileManager.default.fileExists(atPath: folder.path) else {
                Log.backend.warning("共享目录不存在，已跳过：\(folder.path, privacy: .public)")
                return nil
            }
            let device = VZVirtioFileSystemDeviceConfiguration(tag: folder.tag)
            device.share = VZSingleDirectoryShare(
                directory: VZSharedDirectory(
                    url: URL(fileURLWithPath: folder.path),
                    readOnly: folder.readOnly
                )
            )
            return device
        }
    }

    // MARK: - State

    private func transition(to newState: VMState) {
        guard state != newState else { return }
        state = newState
        delegate?.backend(self, didChangeState: newState)
    }
}

extension VZBackend: @preconcurrency VZVirtualMachineDelegate {
    public func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        transition(to: .stopped)
    }

    public func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: any Error) {
        transition(to: .error)
        delegate?.backend(self, didFail: error)
    }
}
