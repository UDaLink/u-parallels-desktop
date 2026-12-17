// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Well-known locations used by every front end. Paths are derived from the
/// product name so that renaming the product in one place moves everything.
public enum AppPaths {
    public static var applicationSupportURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(UPCore.productName, isDirectory: true)
    }

    public static var defaultLibraryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Virtual Machines", isDirectory: true)
    }

    /// Default folder exposed to the guest as drive U:.
    public static var defaultSharedFolderURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("U Parallels Shared", isDirectory: true)
    }

    public static var controlSocketURL: URL {
        applicationSupportURL.appendingPathComponent("control.sock")
    }

    /// 安装源盘缓存（见 `InstallMediaCache`），可跨虚拟机复用。
    public static var installMediaCacheURL: URL {
        applicationSupportURL.appendingPathComponent("install-media", isDirectory: true)
    }

    public static var settingsURL: URL {
        applicationSupportURL.appendingPathComponent("settings.json")
    }
}
