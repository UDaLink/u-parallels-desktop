// SPDX-License-Identifier: Apache-2.0

import Foundation

#if canImport(Virtualization)
    import Virtualization

    /// Apple Virtualization.framework backend. The device graph is assembled in M1;
    /// this type exists from M0 so that the protocol boundary is exercised by tests
    /// and by the app shell.
    @MainActor
    public final class VZBackend: VirtualizationBackend {
        public let kind: BackendKind = .virtualizationFramework
        public private(set) var state: VMState = .stopped

        /// Entitlement required to create a `VZVirtualMachine`.
        public static let requiredEntitlement = "com.apple.security.virtualization"

        private var virtualMachine: VZVirtualMachine?

        public init() {}

        public func validate(_ configuration: VMConfiguration) throws {
            try configuration.validate()
        }

        public func start(configuration: VMConfiguration, delegate: any BackendDelegate) async throws {
            throw UPCoreError.notImplemented("启动虚拟机（M1）")
        }

        public func stop(force: Bool) async throws {
            throw UPCoreError.notImplemented("停止虚拟机（M1）")
        }

        public func pause() async throws {
            throw UPCoreError.notImplemented("暂停虚拟机（M3）")
        }

        public func resume() async throws {
            throw UPCoreError.notImplemented("恢复虚拟机（M3）")
        }
    }
#endif
