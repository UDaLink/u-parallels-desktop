// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Single source of truth for one virtual machine. Persisted as
/// `<bundle>/config.json` with a monotonically increasing `schemaVersion`.
public struct VMConfiguration: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var resources: Resources
    public var storage: Storage
    public var boot: Boot
    public var network: Network
    public var display: Display
    public var audio: Audio
    public var sharedFolders: [SharedFolder]
    public var clipboard: Clipboard
    public var guestTools: GuestTools
    public var install: Install

    /// Unknown top-level keys written by a newer version. Preserved verbatim.
    public var extras: [String: JSONValue]

    public init(
        name: String,
        id: UUID = UUID(),
        createdAt: Date = Date(),
        resources: Resources = Resources(),
        storage: Storage = Storage(),
        boot: Boot = Boot(),
        network: Network = Network(),
        display: Display = Display(),
        audio: Audio = Audio(),
        sharedFolders: [SharedFolder] = [],
        clipboard: Clipboard = Clipboard(),
        guestTools: GuestTools = GuestTools(),
        install: Install = Install()
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.resources = resources
        self.storage = storage
        self.boot = boot
        self.network = network
        self.display = display
        self.audio = audio
        self.sharedFolders = sharedFolders
        self.clipboard = clipboard
        self.guestTools = guestTools
        self.install = install
        self.extras = [:]
    }

    // MARK: - Nested types

    public struct Resources: Codable, Sendable, Equatable {
        public var cpuCount: Int
        public var memorySizeBytes: UInt64

        public init(cpuCount: Int = 8, memorySizeBytes: UInt64 = 8 * 1024 * 1024 * 1024) {
            self.cpuCount = cpuCount
            self.memorySizeBytes = memorySizeBytes
        }
    }

    public struct Storage: Codable, Sendable, Equatable {
        public var diskImage: String
        public var diskSizeBytes: UInt64

        public init(diskImage: String = "disk.asif", diskSizeBytes: UInt64 = 64 * 1024 * 1024 * 1024) {
            self.diskImage = diskImage
            self.diskSizeBytes = diskSizeBytes
        }
    }

    public struct Boot: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable {
            case efi
        }

        public var type: Kind
        public var variableStore: String

        public init(type: Kind = .efi, variableStore: String = "NVRAM.bin") {
            self.type = type
            self.variableStore = variableStore
        }
    }

    public struct Network: Codable, Sendable, Equatable {
        public enum Mode: String, Codable, Sendable {
            case nat
        }

        public var mode: Mode
        public var portForwards: [PortForward]

        public init(mode: Mode = .nat, portForwards: [PortForward] = []) {
            self.mode = mode
            self.portForwards = portForwards
        }
    }

    public struct PortForward: Codable, Sendable, Equatable {
        public enum Transport: String, Codable, Sendable {
            case tcp
            case udp
        }

        public var hostPort: Int
        public var guestPort: Int
        public var transport: Transport

        public init(hostPort: Int, guestPort: Int, transport: Transport = .tcp) {
            self.hostPort = hostPort
            self.guestPort = guestPort
            self.transport = transport
        }

        private enum CodingKeys: String, CodingKey {
            case hostPort
            case guestPort
            case transport = "protocol"
        }
    }

    public struct Display: Codable, Sendable, Equatable {
        public var width: Int
        public var height: Int
        public var ppi: Double

        public init(width: Int = 1920, height: Int = 1200, ppi: Double = 110) {
            self.width = width
            self.height = height
            self.ppi = ppi
        }
    }

    public struct Audio: Codable, Sendable, Equatable {
        public var playback: Bool

        public init(playback: Bool = true) {
            self.playback = playback
        }
    }

    public struct SharedFolder: Codable, Sendable, Equatable {
        public var path: String
        public var readOnly: Bool
        public var tag: String

        public init(path: String, readOnly: Bool = false, tag: String) {
            self.path = path
            self.readOnly = readOnly
            self.tag = tag
        }
    }

    public struct Clipboard: Codable, Sendable, Equatable {
        public var text: Bool
        public var files: Bool

        public init(text: Bool = true, files: Bool = true) {
            self.text = text
            self.files = files
        }
    }

    public struct GuestTools: Codable, Sendable, Equatable {
        public var version: String?
        public var installed: Bool

        public init(version: String? = nil, installed: Bool = false) {
            self.version = version
            self.installed = installed
        }
    }

    public struct Install: Codable, Sendable, Equatable {
        public var isoPath: String?
        public var completed: Bool

        public init(isoPath: String? = nil, completed: Bool = false) {
            self.isoPath = isoPath
            self.completed = completed
        }
    }

    // MARK: - Validation

    public func validate() throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw UPCoreError.invalidConfiguration("名称不能为空")
        }
        guard trimmedName.count <= 64 else {
            throw UPCoreError.invalidConfiguration("名称不能超过 64 个字符")
        }
        guard (2...16).contains(resources.cpuCount) else {
            throw UPCoreError.invalidConfiguration("CPU 核数需在 2–16 之间")
        }
        let memoryGiB = Double(resources.memorySizeBytes) / 1_073_741_824
        guard memoryGiB >= 2, memoryGiB <= 16 else {
            throw UPCoreError.invalidConfiguration("内存需在 2–16 GB 之间")
        }
        guard storage.diskSizeBytes >= 20 * 1_073_741_824 else {
            throw UPCoreError.invalidConfiguration("磁盘不能小于 20 GB")
        }
        guard display.width >= 640, display.height >= 480 else {
            throw UPCoreError.invalidConfiguration("分辨率不能小于 640×480")
        }

        var seenTags = Set<String>()
        for folder in sharedFolders {
            guard folder.path.hasPrefix("/") else {
                throw UPCoreError.invalidConfiguration("共享目录必须是绝对路径：\(folder.path)")
            }
            let allowed = CharacterSet(
                charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
            guard !folder.tag.isEmpty, folder.tag.unicodeScalars.allSatisfy(allowed.contains) else {
                throw UPCoreError.invalidConfiguration("共享目录标签只能包含字母、数字、点、下划线和连字符")
            }
            guard seenTags.insert(folder.tag).inserted else {
                throw UPCoreError.invalidConfiguration("共享目录标签重复：\(folder.tag)")
            }
        }

        var seenForwards = Set<String>()
        for forward in network.portForwards {
            guard (1...65535).contains(forward.hostPort), (1...65535).contains(forward.guestPort) else {
                throw UPCoreError.invalidConfiguration("端口映射超出 1–65535 范围")
            }
            let key = "\(forward.transport.rawValue)/\(forward.hostPort)"
            guard seenForwards.insert(key).inserted else {
                throw UPCoreError.invalidConfiguration("端口映射重复：\(key)")
            }
        }
    }

    // MARK: - Codable with forward-compatible extras

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case id
        case name
        case createdAt
        case resources
        case storage
        case boot
        case network
        case display
        case audio
        case sharedFolders
        case clipboard
        case guestTools
        case install
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .schemaVersion)
        guard version <= Self.currentSchemaVersion else {
            throw UPCoreError.unsupportedSchemaVersion(
                found: version,
                supported: Self.currentSchemaVersion
            )
        }
        self.schemaVersion = version
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.resources = try container.decodeIfPresent(Resources.self, forKey: .resources) ?? Resources()
        self.storage = try container.decodeIfPresent(Storage.self, forKey: .storage) ?? Storage()
        self.boot = try container.decodeIfPresent(Boot.self, forKey: .boot) ?? Boot()
        self.network = try container.decodeIfPresent(Network.self, forKey: .network) ?? Network()
        self.display = try container.decodeIfPresent(Display.self, forKey: .display) ?? Display()
        self.audio = try container.decodeIfPresent(Audio.self, forKey: .audio) ?? Audio()
        self.sharedFolders = try container.decodeIfPresent([SharedFolder].self, forKey: .sharedFolders) ?? []
        self.clipboard = try container.decodeIfPresent(Clipboard.self, forKey: .clipboard) ?? Clipboard()
        self.guestTools = try container.decodeIfPresent(GuestTools.self, forKey: .guestTools) ?? GuestTools()
        self.install = try container.decodeIfPresent(Install.self, forKey: .install) ?? Install()

        var extras: [String: JSONValue] = [:]
        let dynamic = try decoder.container(keyedBy: AnyCodingKey.self)
        for key in dynamic.allKeys where CodingKeys(rawValue: key.stringValue) == nil {
            extras[key.stringValue] = try dynamic.decode(JSONValue.self, forKey: key)
        }
        self.extras = extras
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(resources, forKey: .resources)
        try container.encode(storage, forKey: .storage)
        try container.encode(boot, forKey: .boot)
        try container.encode(network, forKey: .network)
        try container.encode(display, forKey: .display)
        try container.encode(audio, forKey: .audio)
        try container.encode(sharedFolders, forKey: .sharedFolders)
        try container.encode(clipboard, forKey: .clipboard)
        try container.encode(guestTools, forKey: .guestTools)
        try container.encode(install, forKey: .install)

        var dynamic = encoder.container(keyedBy: AnyCodingKey.self)
        for (key, value) in extras where CodingKeys(rawValue: key) == nil {
            try dynamic.encode(value, forKey: AnyCodingKey(key))
        }
    }
}
