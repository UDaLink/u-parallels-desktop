// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UPCore
import UPUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            statusBar
        }
        .navigationTitle(UPCore.productName)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.isWizardPresented = true
                } label: {
                    Label("新建虚拟机", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $model.isWizardPresented) {
            NewVMWizardView()
                .environment(model)
        }
        .frame(minWidth: 720, minHeight: 480)
    }

    @ViewBuilder
    private var content: some View {
        if model.configurations.isEmpty {
            EmptyLibraryView {
                model.isWizardPresented = true
            }
        } else {
            List(model.configurations, id: \.id) { configuration in
                row(for: configuration)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        open(configuration)
                    }
                    .contextMenu {
                        Button("打开") { open(configuration) }
                        Button("在 Finder 中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([
                                model.library.rootURL.appendingPathComponent(configuration.name)
                                    .appendingPathExtension(UPCore.bundleExtension)
                            ])
                        }
                    }
            }
            .listStyle(.inset)
        }
    }

    private func row(for configuration: VMConfiguration) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(configuration.name)
                    .font(.headline)
                Text(resourceSummary(for: configuration))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(state(for: configuration).displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("打开")
                .foregroundStyle(.tint)
        }
        .padding(.vertical, 4)
    }

    private func state(for configuration: VMConfiguration) -> VMState {
        model.sessions[configuration.id]?.state ?? .stopped
    }

    private func open(_ configuration: VMConfiguration) {
        model.openVMWindow(for: configuration)
    }

    private func resourceSummary(for configuration: VMConfiguration) -> String {
        let memory = ByteCountFormatter.string(
            fromByteCount: Int64(configuration.resources.memorySizeBytes),
            countStyle: .memory
        )
        return "\(configuration.resources.cpuCount) 核 · \(memory)"
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if let loadError = model.loadError {
                Label(loadError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else {
                Text(model.library.rootURL.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text("\(model.configurations.count) 台虚拟机")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(UPCore.productName) \(UPCore.version)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
