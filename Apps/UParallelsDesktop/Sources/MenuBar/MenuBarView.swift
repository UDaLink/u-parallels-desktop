// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI
import UPCore

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if model.sessions.isEmpty {
            Text("没有打开中的虚拟机")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(Array(model.sessions), id: \.key) { id, session in
                Button("\(session.configuration.name) — \(session.state.displayName)") {
                    openWindow(id: "vm", value: id)
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }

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
