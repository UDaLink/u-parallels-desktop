// SPDX-License-Identifier: Apache-2.0

/// Backend abstraction required by ADR-0001. v1 ships only the Apple
/// Virtualization.framework implementation; a QEMU backend can be added later
/// without touching the UI or the CLI.
public enum BackendKind: String, Codable, Sendable {
    case virtualizationFramework
    case qemu
}

@MainActor
public protocol BackendDelegate: AnyObject {
    func backend(_ backend: any VirtualizationBackend, didChangeState state: VMState)
    func backend(_ backend: any VirtualizationBackend, didFail error: any Error)
}

@MainActor
public protocol VirtualizationBackend: AnyObject {
    var kind: BackendKind { get }
    var state: VMState { get }

    func validate(_ configuration: VMConfiguration) throws
    func start(configuration: VMConfiguration, bundle: VMBundle, delegate: any BackendDelegate) async throws
    func stop(force: Bool) async throws
    func pause() async throws
    func resume() async throws
}
