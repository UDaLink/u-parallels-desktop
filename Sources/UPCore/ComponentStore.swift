// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Locates external guest components that are not shipped in this repository.
/// Versions are pinned in `Config/versions.json`; the app never downloads a
/// component silently.
public struct ComponentStore: Sendable {
    public static let virtioWinVersion = "0.1.302"
    public static let virtioWinFileName = "virtio-win-\(virtioWinVersion).iso"

    public let rootURL: URL

    public init(rootURL: URL = AppPaths.applicationSupportURL.appendingPathComponent("components", isDirectory: true)) {
        self.rootURL = rootURL
    }

    public var virtioWinURL: URL {
        rootURL.appendingPathComponent(Self.virtioWinFileName)
    }

    /// U Tools installation medium, attached to every VM so the first-logon
    /// command in `answer.iso` can find `\utools\uinstall.cmd`.
    public static let toolsISOFileName = "utools.iso"

    /// Directory that holds `app/`, `winfsp.msi` and the installer scripts.
    /// Produced by `scripts/build-tools-payload.sh`.
    public var toolsPayloadURL: URL {
        rootURL.appendingPathComponent("utools-payload", isDirectory: true)
    }

    /// Returns the first existing U Tools payload, in the same order as the
    /// virtio-win lookup: override, Application Support, local build cache.
    public func existingToolsPayload() -> URL? {
        var candidates: [URL] = []
        if let override = ProcessInfo.processInfo.environment["UP_TOOLS_PAYLOAD"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override))
        }
        candidates.append(toolsPayloadURL)
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("build/utools-payload")
        )

        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Returns the first existing U Tools ISO. Order matches the payload lookup:
    /// override, Application Support, local build cache.
    public func existingToolsISO() -> URL? {
        var candidates: [URL] = []
        if let override = ProcessInfo.processInfo.environment["UP_TOOLS_ISO"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override))
        }
        candidates.append(rootURL.appendingPathComponent(Self.toolsISOFileName))
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("build/\(Self.toolsISOFileName)")
        )

        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Returns the first existing virtio-win ISO. Order: explicit environment
    /// override, application support, then the local build cache used in
    /// development.
    public func existingVirtioWinISO() -> URL? {
        var candidates: [URL] = []
        if let override = ProcessInfo.processInfo.environment["UP_VIRTIO_WIN_ISO"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override))
        }
        candidates.append(virtioWinURL)
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("build/components/\(Self.virtioWinFileName)")
        )

        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func requireVirtioWinISO() throws -> URL {
        guard let url = existingVirtioWinISO() else {
            throw UPCoreError.io(
                "找不到 \(Self.virtioWinFileName)。请运行 scripts/fetch-components.sh，或在向导里手动选择 virtio-win ISO。"
            )
        }
        return url
    }
}
