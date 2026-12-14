// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing
import UPCore

@Suite("VMLibrary")
struct VMLibraryTests {
    @Test("枚举按名称排序并跳过损坏配置")
    func enumeratesAndSkipsBroken() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("UPLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let library = VMLibrary(rootURL: root)
        _ = try library.create(name: "Beta")
        _ = try library.create(name: "Alpha")

        let broken = root.appendingPathComponent("Broken").appendingPathExtension(UPCore.bundleExtension)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: broken.appendingPathComponent("config.json"))

        let configurations = try library.configurations()
        #expect(configurations.map(\.name) == ["Alpha", "Beta"])
    }
}
