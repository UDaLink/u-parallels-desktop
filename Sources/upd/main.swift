// SPDX-License-Identifier: Apache-2.0

import Foundation
import UPCore

#if canImport(Darwin)
    import Darwin
#endif

private struct VMSummary: Codable {
    let name: String
    let id: UUID
    let cpuCount: Int
    let memorySizeBytes: UInt64
    let path: String
}

private func write(_ text: String, to handle: FileHandle = .standardOutput) {
    handle.write(Data(text.utf8))
}

private func fail(_ message: String, code: Int32 = 1) -> Never {
    write(message + "\n", to: .standardError)
    exit(code)
}

private func usage() -> String {
    """
    \(UPCore.cliName) — \(UPCore.productName) 命令行

    用法：
      \(UPCore.cliName) <命令> [选项]

    命令：
      list               列出虚拟机
      info <名称>         显示一台虚拟机的配置
      version            显示版本
      help               显示本帮助
      create | start | stop | pause | resume | delete
                         预留命令，M1 起提供

    选项：
      --library <路径>    指定虚拟机库目录（默认 ~/Virtual Machines）
      --json             以 JSON 输出
      --version          显示版本
      --help             显示本帮助
    """
}

@MainActor
private func printVersion() {
    if jsonOutput {
        let payload: [String: String] = [
            "name": UPCore.productName,
            "executable": UPCore.cliName,
            "version": UPCore.version,
            "bundleIdentifier": UPCore.bundleIdentifier,
        ]
        if let data = try? JSONCoding.encoder.encode(payload) {
            write(String(decoding: data, as: UTF8.self) + "\n")
        }
    } else {
        write("\(UPCore.cliName) \(UPCore.version) (\(UPCore.productName))\n")
    }
}

private func memoryString(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
}

@MainActor
private func printList(libraryURL: URL) {
    do {
        let library = VMLibrary(rootURL: libraryURL)
        let configurations = try library.configurations()

        if jsonOutput {
            let summaries = configurations.map { configuration in
                VMSummary(
                    name: configuration.name,
                    id: configuration.id,
                    cpuCount: configuration.resources.cpuCount,
                    memorySizeBytes: configuration.resources.memorySizeBytes,
                    path:
                        libraryURL
                        .appendingPathComponent(configuration.name)
                        .appendingPathExtension(UPCore.bundleExtension)
                        .path
                )
            }
            let data = try JSONCoding.encoder.encode(summaries)
            write(String(decoding: data, as: UTF8.self) + "\n")
            return
        }

        guard !configurations.isEmpty else {
            write("（没有虚拟机）\n")
            return
        }

        let rows = configurations.map { configuration in
            (
                configuration.name,
                "\(configuration.resources.cpuCount) 核",
                memoryString(configuration.resources.memorySizeBytes)
            )
        }
        let nameWidth = max(4, rows.map { $0.0.count }.max() ?? 4)
        let cpuWidth = max(3, rows.map { $0.1.count }.max() ?? 3)

        write("名称".padding(toLength: nameWidth, withPad: " ", startingAt: 0) + "  ")
        write("CPU".padding(toLength: cpuWidth, withPad: " ", startingAt: 0) + "  ")
        write("内存\n")
        for row in rows {
            write(row.0.padding(toLength: nameWidth, withPad: " ", startingAt: 0) + "  ")
            write(row.1.padding(toLength: cpuWidth, withPad: " ", startingAt: 0) + "  ")
            write(row.2 + "\n")
        }
    } catch {
        fail(error.localizedDescription)
    }
}

@MainActor
private func printInfo(name: String, libraryURL: URL) {
    do {
        let library = VMLibrary(rootURL: libraryURL)
        let bundle = try library.bundle(named: name)
        let configuration = try bundle.loadConfiguration()

        if jsonOutput {
            let data = try JSONCoding.encoder.encode(configuration)
            write(String(decoding: data, as: UTF8.self) + "\n")
            return
        }

        write("名称：\(configuration.name)\n")
        write("ID：\(configuration.id.uuidString)\n")
        write("位置：\(bundle.url.path)\n")
        write("CPU：\(configuration.resources.cpuCount) 核\n")
        write("内存：\(memoryString(configuration.resources.memorySizeBytes))\n")
        let diskGiB = Double(configuration.storage.diskSizeBytes) / 1_073_741_824
        write("磁盘：\(String(format: "%.0f", diskGiB)) GB（\(configuration.storage.diskImage)）\n")
        write("网络：NAT，端口映射 \(configuration.network.portForwards.count) 条\n")
        if configuration.sharedFolders.isEmpty {
            write("共享目录：无\n")
        } else {
            write("共享目录：\n")
            for folder in configuration.sharedFolders {
                let mode = folder.readOnly ? "只读" : "读写"
                write("  - \(folder.path)（\(mode)，标签 \(folder.tag)）\n")
            }
        }
        let tools = configuration.guestTools.installed ? "已安装" : "未安装"
        write("U Tools：\(tools)\n")
    } catch {
        fail(error.localizedDescription)
    }
}

// MARK: - Entry point

var libraryURL = AppPaths.defaultLibraryURL
var jsonOutput = false
var positional: [String] = []

var iterator = CommandLine.arguments.dropFirst().makeIterator()
while let argument = iterator.next() {
    switch argument {
    case "--library":
        guard let value = iterator.next() else {
            fail("--library 需要一个路径", code: 2)
        }
        libraryURL = URL(fileURLWithPath: value).standardizedFileURL
    case "--json":
        jsonOutput = true
    case "--version":
        positional.append("version")
    case "--help", "-h":
        positional.append("help")
    default:
        positional.append(argument)
    }
}

let command = positional.first ?? "help"
let arguments = Array(positional.dropFirst())

switch command {
case "help":
    write(usage() + "\n")
case "version":
    printVersion()
case "list":
    printList(libraryURL: libraryURL)
case "info":
    guard let name = arguments.first else {
        fail("info 需要虚拟机名称。", code: 2)
    }
    printInfo(name: name, libraryURL: libraryURL)
case "create", "start", "stop", "pause", "resume", "delete":
    fail("“\(command)” 将在 M1 起提供。")
default:
    write(usage() + "\n", to: .standardError)
    exit(2)
}
