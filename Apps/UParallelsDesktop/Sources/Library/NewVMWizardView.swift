// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI
import UPCore
import UniformTypeIdentifiers

/// The one-step creation sheet. It collects only what the M1 installer needs;
/// later milestones extend it with U Tools and hardware options.
struct NewVMWizardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow

    @State private var name = "Windows 11"
    @State private var isoPath = ""
    @State private var cpuCount = 8
    @State private var memoryGiB = 8
    @State private var diskGiB: UInt64 = 64
    @State private var sharedPaths: [String] = []

    @State private var isCreating = false
    @State private var progress = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section("安装镜像") {
                    LabeledContent("Windows 11 ARM64") {
                        HStack(spacing: 8) {
                            Text(isoPath.isEmpty ? "未选择" : isoPath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(isoPath.isEmpty ? .secondary : .primary)
                            Button("选择…") { chooseISO() }
                        }
                    }
                    Text("使用原版 ISO，应用会自动生成高速安装源盘与应答光盘，安装全程无需手动操作。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("名称") {
                    TextField("名称", text: $name)
                }

                Section("资源") {
                    Stepper("CPU：\(cpuCount) 核", value: $cpuCount, in: 2...16)
                    Stepper("内存：\(memoryGiB) GB", value: $memoryGiB, in: 2...16, step: 2)
                    Stepper(
                        "磁盘：\(diskGiB) GB",
                        value: $diskGiB,
                        in: 40...512,
                        step: 8
                    )
                }

                Section("共享目录") {
                    if sharedPaths.isEmpty {
                        Text("无")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(sharedPaths, id: \.self) { path in
                            HStack {
                                Text(path)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    sharedPaths.removeAll { $0 == path }
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .help("移除")
                            }
                        }
                    }
                    Button("添加…") { addSharedFolder() }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if isCreating {
                    ProgressView()
                        .controlSize(.small)
                    Text(progress)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isCreating)
                Button("创建") {
                    Task { await create() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canCreate)
            }
            .padding(16)
        }
        .frame(width: 600, height: 680)
        .interactiveDismissDisabled(isCreating)
    }

    private var canCreate: Bool {
        !isCreating
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isoPath.isEmpty
    }

    private func chooseISO() {
        let panel = NSOpenPanel()
        panel.title = "选择 Windows 11 ARM64 安装镜像"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let type = UTType(filenameExtension: "iso") {
            panel.allowedContentTypes = [type]
        }
        if panel.runModal() == .OK, let url = panel.url {
            isoPath = url.path
        }
    }

    private func addSharedFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择共享目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls where !sharedPaths.contains(url.path) {
                sharedPaths.append(url.path)
            }
        }
    }

    private func create() async {
        errorMessage = nil
        isCreating = true
        progress = "准备…"
        defer { isCreating = false }

        do {
            let components = ComponentStore()
            let virtioWinISO = try components.requireVirtioWinISO()
            let folders = sharedPaths.enumerated().map { index, path in
                VMConfiguration.SharedFolder(path: path, readOnly: false, tag: "share\(index + 1)")
            }
            let request = VMCreateRequest(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                isoPath: isoPath,
                cpuCount: cpuCount,
                memorySizeBytes: UInt64(memoryGiB) * 1_073_741_824,
                diskSizeBytes: diskGiB * 1_073_741_824,
                sharedFolders: folders,
                virtioWinISO: virtioWinISO
            )
            let creator = VMCreator(library: model.library, components: components)
            let bundle = try await creator.create(request) { message in
                progress = message
            }
            let configuration = try bundle.loadConfiguration()
            model.reload()
            dismiss()
            openWindow(id: "vm", value: configuration.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
