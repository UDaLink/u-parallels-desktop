// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A directory of `.upvm` bundles. The library never owns a running VM; it only
/// enumerates and creates bundles on disk.
public struct VMLibrary: Sendable {
    public let rootURL: URL

    public init(rootURL: URL = AppPaths.defaultLibraryURL) {
        self.rootURL = rootURL
    }

    public func ensureRootExists() throws {
        do {
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        } catch {
            throw UPCoreError.io("无法创建虚拟机库目录：\(error.localizedDescription)")
        }
    }

    public func bundles() throws -> [VMBundle] {
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return [] }
        do {
            let contents = try FileManager.default.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            return
                contents
                .filter { $0.pathExtension == UPCore.bundleExtension }
                .map(VMBundle.init(url:))
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            throw UPCoreError.io("无法读取虚拟机库：\(error.localizedDescription)")
        }
    }

    /// Loads every readable configuration. Broken bundles are skipped so one bad
    /// folder cannot make the whole library unusable.
    public func configurations() throws -> [VMConfiguration] {
        try bundles().compactMap { bundle in
            do {
                return try bundle.loadConfiguration()
            } catch {
                Log.bundle.error(
                    "Skipping unreadable bundle \(bundle.url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
                return nil
            }
        }
    }

    public func create(
        name: String,
        configure: (inout VMConfiguration) -> Void = { _ in }
    ) throws -> VMBundle {
        try ensureRootExists()
        var configuration = VMConfiguration(name: name)
        configure(&configuration)
        return try VMBundle.create(configuration: configuration, in: rootURL)
    }

    public func bundle(named name: String) throws -> VMBundle {
        guard let bundle = try bundles().first(where: { $0.name == name }) else {
            throw UPCoreError.bundleNotFound(name)
        }
        return bundle
    }
}
