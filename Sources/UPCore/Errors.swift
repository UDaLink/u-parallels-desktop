// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Errors surfaced by the engine. Each case carries enough context to render a
/// user-facing message without exposing internal paths or identifiers.
public enum UPCoreError: Error, LocalizedError, Sendable, Equatable {
    case notImplemented(String)
    case invalidConfiguration(String)
    case bundleNotFound(String)
    case bundleAlreadyExists(String)
    case bundleInUse(pid: Int32)
    case unsupportedSchemaVersion(found: Int, supported: Int)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .notImplemented(let feature):
            return "\(feature) 尚未实现。"
        case .invalidConfiguration(let reason):
            return "虚拟机配置无效：\(reason)"
        case .bundleNotFound(let name):
            return "找不到虚拟机“\(name)”。"
        case .bundleAlreadyExists(let name):
            return "虚拟机“\(name)”已存在。"
        case .bundleInUse(let pid):
            return "该虚拟机正在被进程 \(pid) 使用。"
        case .unsupportedSchemaVersion(let found, let supported):
            return "配置版本 \(found) 高于本版本支持的 \(supported)，请升级 U Parallels Desktop。"
        case .io(let message):
            return "读写失败：\(message)"
        }
    }
}
