// SPDX-License-Identifier: Apache-2.0

/// Lifecycle of a virtual machine. The same values are used by the GUI, the menu
/// bar item and `upd`, and are persisted only for diagnostics — never as truth.
public enum VMState: String, Codable, Sendable, CaseIterable {
    case stopped
    case starting
    case running
    case paused
    case stopping
    case error

    public var displayName: String {
        switch self {
        case .stopped: return "已停止"
        case .starting: return "启动中"
        case .running: return "运行中"
        case .paused: return "已暂停"
        case .stopping: return "停止中"
        case .error: return "错误"
        }
    }
}
