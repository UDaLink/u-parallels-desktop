// SPDX-License-Identifier: Apache-2.0

import Foundation
import os

/// Log channels. Keep categories stable: support bundles and `log stream`
/// predicates depend on them.
public enum Log {
    private static let subsystem = UPCore.bundleIdentifier

    public static let core = Logger(subsystem: subsystem, category: "core")
    public static let bundle = Logger(subsystem: subsystem, category: "bundle")
    public static let backend = Logger(subsystem: subsystem, category: "backend")
    public static let guest = Logger(subsystem: subsystem, category: "guest")
    public static let cli = Logger(subsystem: subsystem, category: "cli")
}
