// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI
import UPCore

struct MenuBarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Text("没有运行中的虚拟机")
            .font(.caption)
            .foregroundStyle(.secondary)

        Divider()

        Button("显示主窗口") {
            NSApp.activate(ignoringOtherApps: true)
        }

        Button("重新载入虚拟机库") {
            model.reload()
        }

        Divider()

        Button("退出 \(UPCore.productName)") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
