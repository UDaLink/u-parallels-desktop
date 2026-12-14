// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI
import UPCore
import Virtualization

/// A native Virtualization.framework display. System key combinations are
/// forwarded to the guest while the view has focus so the Windows installer can
/// receive them.
struct VirtualMachineView: NSViewRepresentable {
    let machine: VZVirtualMachine

    func makeNSView(context: Context) -> VZVirtualMachineView {
        let view = VZVirtualMachineView()
        view.virtualMachine = machine
        view.capturesSystemKeys = true
        view.automaticallyReconfiguresDisplay = true
        return view
    }

    func updateNSView(_ view: VZVirtualMachineView, context: Context) {
        if view.virtualMachine !== machine {
            view.virtualMachine = machine
        }
    }
}

struct VMWindowView: View {
    let vmID: UUID

    @Environment(AppModel.self) private var model
    @State private var session: VMSession?
    @State private var loadError: String?

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            statusBar
        }
        .frame(minWidth: 800, minHeight: 560)
        .toolbar {
            toolbarContent
        }
        .task {
            await loadSession()
        }
        .onDisappear {
            guard let session else { return }
            Task { await session.shutdown() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let session {
            if let client = session.displayClient, session.displayError == nil {
                VNCViewRepresentable(client: client)
            } else if session.qemuBackend != nil {
                VStack(spacing: 12) {
                    if session.displayError == nil {
                        ProgressView()
                    }
                    Text(session.displayError ?? "正在连接虚拟机画面…")
                        .font(.callout)
                        .foregroundStyle(session.displayError == nil ? Color.secondary : Color.red)
                    if session.displayError != nil {
                        Button("重试") {
                            Task { await session.connectDisplay() }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let machine = session.virtualMachine, session.state != .stopped {
                VirtualMachineView(machine: machine)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(session.state.displayName)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        } else if let loadError {
            ContentUnavailableView {
                Label("无法打开虚拟机", systemImage: "exclamationmark.triangle")
            } description: {
                Text(loadError)
            }
        } else {
            ProgressView()
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if let session {
                Button {
                    Task { await session.togglePause() }
                } label: {
                    Label(
                        session.state == .paused ? "继续" : "暂停",
                        systemImage: session.state == .paused ? "play.fill" : "pause.fill"
                    )
                }
                .disabled(session.state != .running && session.state != .paused)

                Button {
                    Task { await session.stop() }
                } label: {
                    Label("停止", systemImage: "stop.fill")
                }
                .disabled(session.state == .stopped || session.state == .stopping)

                if session.state == .stopped || session.state == .error {
                    Button {
                        Task { await session.start() }
                    } label: {
                        Label("启动", systemImage: "play.fill")
                    }
                }
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if let errorMessage = session?.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            } else if let session {
                Text(session.state.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(session.configuration.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                channelIndicator(
                    active: session.toolsStatus.connected,
                    title: session.toolsStatus.connected
                        ? "U Tools \(session.toolsStatus.version ?? "")" : "U Tools 未连接"
                )
                channelIndicator(active: session.sharedFolderReady, title: "U:")
            }
            Spacer()
            Text("\(UPCore.productName) \(UPCore.version)")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func channelIndicator(active: Bool, title: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(active ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 6, height: 6)
            Text(title)
                .font(.caption)
                .foregroundStyle(active ? Color.secondary : Color.secondary.opacity(0.6))
        }
    }

    private func loadSession() async {
        guard session == nil else { return }
        guard let loaded = model.session(for: vmID) else {
            loadError = "在虚拟机库里找不到这台虚拟机。"
            return
        }
        session = loaded
        await loaded.start()
    }
}
