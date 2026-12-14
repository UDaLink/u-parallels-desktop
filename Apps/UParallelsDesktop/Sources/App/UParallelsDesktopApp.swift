// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UPCore

@main
struct UParallelsDesktopApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup(UPCore.productName) {
            LibraryView()
                .environment(model)
        }
        .defaultSize(width: 1000, height: 660)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建虚拟机…") {
                    model.isWizardPresented = true
                }
                .keyboardShortcut("n")
            }
            CommandGroup(after: .appInfo) {
                Button("重新载入虚拟机库") {
                    model.reload()
                }
                .keyboardShortcut("r")
            }
        }

        MenuBarExtra(UPCore.productName, systemImage: "desktopcomputer") {
            MenuBarView()
                .environment(model)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
