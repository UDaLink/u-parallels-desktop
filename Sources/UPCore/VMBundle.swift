// SPDX-License-Identifier: Apache-2.0

import Foundation

/// On-disk layout of a `.upvm` bundle.
///
/// ```
/// Windows 11.upvm/
/// ├── config.json
/// ├── disk.asif
/// ├── NVRAM.bin
/// ├── answer.iso
/// ├── guest-secret
/// ├── runtime.lock
/// └── logs/
/// ```
public struct VMBundle: Sendable, Hashable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public var name: String {
        url.deletingPathExtension().lastPathComponent
    }

    public var configURL: URL { url.appendingPathComponent("config.json") }
    public var diskURL: URL { url.appendingPathComponent("disk.asif") }
    public var nvramURL: URL { url.appendingPathComponent("NVRAM.bin") }
    public var answerISOURL: URL { url.appendingPathComponent("answer.iso") }

    /// Presence means the guest has the virtio-gpu driver installed. Until then
    /// the VM boots on ramfb, which Windows Setup can drive without a driver.
    public var gpuReadyURL: URL { url.appendingPathComponent("runtime/gpu-ready") }
    public var secretURL: URL { url.appendingPathComponent("guest-secret") }
    public var lockURL: URL { url.appendingPathComponent("runtime.lock") }
    public var logsURL: URL { url.appendingPathComponent("logs", isDirectory: true) }

    // MARK: - Creation

    /// Creates the bundle directory, writes `config.json` and provisions the
    /// per-VM guest secret. Fails if the bundle already exists.
    @discardableResult
    public static func create(
        configuration: VMConfiguration,
        in library: URL
    ) throws -> VMBundle {
        try configuration.validate()
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)

        let bundle = VMBundle(
            url: library.appendingPathComponent(configuration.name)
                .appendingPathExtension(UPCore.bundleExtension))

        guard !FileManager.default.fileExists(atPath: bundle.url.path) else {
            throw UPCoreError.bundleAlreadyExists(configuration.name)
        }

        do {
            try FileManager.default.createDirectory(at: bundle.url, withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: bundle.logsURL, withIntermediateDirectories: true)
            try bundle.save(configuration)
            try bundle.writeGuestSecret()
            Log.bundle.info("Created bundle at \(bundle.url.path, privacy: .public)")
            return bundle
        } catch {
            try? FileManager.default.removeItem(at: bundle.url)
            throw error
        }
    }

    // MARK: - Configuration

    public func loadConfiguration() throws -> VMConfiguration {
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            throw UPCoreError.bundleNotFound(name)
        }
        do {
            let data = try Data(contentsOf: configURL)
            return try JSONCoding.decoder.decode(VMConfiguration.self, from: data)
        } catch let error as UPCoreError {
            throw error
        } catch {
            throw UPCoreError.io("无法读取 \(configURL.lastPathComponent)：\(error.localizedDescription)")
        }
    }

    /// Writes the configuration atomically so a crash never leaves a truncated
    /// `config.json` behind.
    public func save(_ configuration: VMConfiguration) throws {
        try configuration.validate()
        do {
            let data = try JSONCoding.encoder.encode(configuration)
            try data.write(to: configURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: configURL.path
            )
        } catch let error as UPCoreError {
            throw error
        } catch {
            throw UPCoreError.io("无法写入 config.json：\(error.localizedDescription)")
        }
    }

    // MARK: - Guest secret

    private func writeGuestSecret() throws {
        var bytes = [UInt8](repeating: 0, count: 32)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: .min ... .max)
        }
        let secret = bytes.map { String(format: "%02x", $0) }.joined()
        guard let data = secret.data(using: .utf8) else {
            throw UPCoreError.io("无法生成客户机密钥")
        }
        try data.write(to: secretURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: secretURL.path
        )
    }

    public func guestSecret() throws -> String {
        let data = try Data(contentsOf: secretURL)
        guard let secret = String(data: data, encoding: .utf8) else {
            throw UPCoreError.io("客户机密钥格式错误")
        }
        return secret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Runtime lock

    public struct Lock: Codable, Sendable, Equatable {
        public var pid: Int32
        public var startedAt: Date
        /// PID of the QEMU process owned by this lock. It outlives the app when
        /// the app is killed, so a stale app PID alone must not authorize a
        /// second QEMU against the same disk.
        public var qemuPID: Int32?

        public init(pid: Int32, startedAt: Date = Date(), qemuPID: Int32? = nil) {
            self.pid = pid
            self.startedAt = startedAt
            self.qemuPID = qemuPID
        }
    }

    public func currentLock() throws -> Lock? {
        guard FileManager.default.fileExists(atPath: lockURL.path) else { return nil }
        let data = try Data(contentsOf: lockURL)
        return try? JSONCoding.decoder.decode(Lock.self, from: data)
    }

    /// Claims exclusive ownership of the running VM. A stale lock whose process
    /// is gone is replaced instead of blocking the user forever.
    @discardableResult
    public func acquireLock() throws -> Lock {
        if let existing = try currentLock() {
            if Self.isProcessAlive(existing.pid) {
                throw UPCoreError.bundleInUse(pid: existing.pid)
            }
            if let qemuPID = existing.qemuPID, Self.isProcessAlive(qemuPID) {
                throw UPCoreError.bundleInUse(pid: qemuPID)
            }
        }
        let lock = Lock(pid: getpid())
        do {
            let data = try JSONCoding.encoder.encode(lock)
            try data.write(to: lockURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: lockURL.path
            )
            return lock
        } catch {
            throw UPCoreError.io("无法写入 runtime.lock：\(error.localizedDescription)")
        }
    }

    public func releaseLock() {
        try? FileManager.default.removeItem(at: lockURL)
    }

    /// Records the QEMU child so a later launch can detect an orphaned VM even
    /// after the owning app process has exited.
    public func recordQEMUProcess(_ pid: Int32) {
        guard var lock = try? currentLock(), lock.pid == getpid() else { return }
        lock.qemuPID = pid
        try? writeLock(lock)
    }

    public func clearQEMUProcess() {
        guard var lock = try? currentLock(), lock.pid == getpid(), lock.qemuPID != nil else { return }
        lock.qemuPID = nil
        try? writeLock(lock)
    }

    private func writeLock(_ lock: Lock) throws {
        let data = try JSONCoding.encoder.encode(lock)
        try data.write(to: lockURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: lockURL.path
        )
    }

    static func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }
}
