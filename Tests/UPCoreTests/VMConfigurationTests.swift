// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
import UPCore

@Suite("VMConfiguration")
struct VMConfigurationTests {
    @Test("默认配置通过校验")
    func defaultConfigurationValidates() throws {
        let configuration = VMConfiguration(name: "Windows 11")
        try configuration.validate()
        #expect(configuration.schemaVersion == VMConfiguration.currentSchemaVersion)
        #expect(configuration.resources.cpuCount == 8)
        #expect(configuration.network.mode == .nat)
    }

    @Test("编解码保持字段一致")
    func roundTrip() throws {
        var configuration = VMConfiguration(name: "测试机", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        configuration.resources = .init(cpuCount: 6, memorySizeBytes: 6 * 1_073_741_824)
        configuration.sharedFolders = [
            .init(path: "/Users/example/Downloads", readOnly: true, tag: "downloads")
        ]
        configuration.network.portForwards = [
            .init(hostPort: 3389, guestPort: 3389, transport: .tcp)
        ]

        let data = try JSONCoding.encoder.encode(configuration)
        let decoded = try JSONCoding.decoder.decode(VMConfiguration.self, from: data)
        #expect(decoded == configuration)
    }

    @Test("未知字段在保存后仍然保留")
    func preservesUnknownKeys() throws {
        let json = """
            {
              "schemaVersion": 1,
              "id": "0F5C2E9A-6D5B-4C2A-9E1F-3B8A7C4D5E6F",
              "name": "Windows 11",
              "createdAt": "2026-12-14T00:00:00Z",
              "futureKey": { "enabled": true, "level": 2 }
            }
            """
        let decoded = try JSONCoding.decoder.decode(VMConfiguration.self, from: Data(json.utf8))
        #expect(decoded.extras["futureKey"] == .object(["enabled": .bool(true), "level": .int(2)]))

        let encoded = try JSONCoding.encoder.encode(decoded)
        let redecoded = try JSONCoding.decoder.decode(VMConfiguration.self, from: encoded)
        #expect(redecoded.extras["futureKey"] == decoded.extras["futureKey"])
    }

    @Test("高于当前版本的配置被拒绝")
    func rejectsNewerSchema() {
        let json = """
            {
              "schemaVersion": 99,
              "id": "0F5C2E9A-6D5B-4C2A-9E1F-3B8A7C4D5E6F",
              "name": "Windows 11",
              "createdAt": "2026-12-14T00:00:00Z"
            }
            """
        #expect(throws: UPCoreError.self) {
            try JSONCoding.decoder.decode(VMConfiguration.self, from: Data(json.utf8))
        }
    }

    @Test(
        "非法资源与共享目录被拒绝",
        arguments: [
            ("", "空名称"),
            ("合法", "非法内存"),
            ("合法", "重复标签"),
        ])
    func rejectsInvalidConfiguration(name: String, variant: String) {
        var configuration = VMConfiguration(name: name)
        switch variant {
        case "非法内存":
            configuration.resources.memorySizeBytes = 512 * 1_048_576
        case "重复标签":
            configuration.sharedFolders = [
                .init(path: "/tmp/a", tag: "same"),
                .init(path: "/tmp/b", tag: "same"),
            ]
        default:
            break
        }
        #expect(throws: UPCoreError.self) {
            try configuration.validate()
        }
    }
}
