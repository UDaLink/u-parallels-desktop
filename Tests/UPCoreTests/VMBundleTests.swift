// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
import UPCore

@Suite("VMBundle")
struct VMBundleTests {
    private func makeLibrary() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("UPCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("创建、读取与密钥")
    func createAndLoad() throws {
        let library = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: library) }

        let configuration = VMConfiguration(name: "Windows 11")
        let bundle = try VMBundle.create(configuration: configuration, in: library)

        #expect(FileManager.default.fileExists(atPath: bundle.configURL.path))
        #expect(FileManager.default.fileExists(atPath: bundle.logsURL.path))

        let loaded = try bundle.loadConfiguration()
        #expect(loaded.name == "Windows 11")

        let secret = try bundle.guestSecret()
        #expect(secret.count == 64)

        let attributes = try FileManager.default.attributesOfItem(atPath: bundle.secretURL.path)
        let permissions = attributes[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
    }

    @Test("同名虚拟机不能重复创建")
    func rejectsDuplicate() throws {
        let library = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: library) }

        _ = try VMBundle.create(configuration: VMConfiguration(name: "重复"), in: library)
        #expect(throws: UPCoreError.self) {
            try VMBundle.create(configuration: VMConfiguration(name: "重复"), in: library)
        }
    }

    @Test("运行锁阻止双开并清理陈旧锁")
    func lockBehaviour() throws {
        let library = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: library) }

        let bundle = try VMBundle.create(configuration: VMConfiguration(name: "锁测试"), in: library)
        try bundle.acquireLock()

        #expect(throws: UPCoreError.self) {
            try bundle.acquireLock()
        }
        bundle.releaseLock()

        let stale = VMBundle.Lock(pid: 999_999)
        let data = try JSONCoding.encoder.encode(stale)
        try data.write(to: bundle.lockURL)

        #expect(try bundle.currentLock()?.pid == 999_999)
        try bundle.acquireLock()
        #expect(try bundle.currentLock()?.pid == getpid())
    }
}
