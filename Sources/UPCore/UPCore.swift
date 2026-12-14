// SPDX-License-Identifier: Apache-2.0

/// Global identity of the engine. Every front end (app, menu bar, CLI) reads
/// these values instead of hard-coding product strings.
public enum UPCore {
    /// Product name used in UI, documents and logs. Never abbreviate it.
    public static let productName = "U Parallels Desktop"

    /// Engine marketing version. Keep in sync with `Config/version.env`.
    public static let version = "0.1.0"

    /// Identifier shared by the app, CLI and logging subsystem.
    public static let bundleIdentifier = "com.udalink.uparallels"

    /// Command line executable name. The only abbreviation allowed in the project.
    public static let cliName = "upd"

    /// Virtual machine bundle extension, without the leading dot.
    public static let bundleExtension = "upvm"
}
