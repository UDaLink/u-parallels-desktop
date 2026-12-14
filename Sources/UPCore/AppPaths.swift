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

    public static var controlSocketURL: URL {
        applicationSupportURL.appendingPathComponent("control.sock")
    }

    public static var settingsURL: URL {
        applicationSupportURL.appendingPathComponent("settings.json")
    }
}
