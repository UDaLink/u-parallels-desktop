// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI
import UPCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("虚拟机库") {
                LabeledContent("位置", value: model.library.rootURL.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.open(model.library.rootURL)
                }
            }

            Section("关于") {
                LabeledContent("版本", value: UPCore.version)
                LabeledContent("引擎", value: "Apple Virtualization.framework")
                LabeledContent("许可证", value: "Apache-2.0")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding()
    }
}
