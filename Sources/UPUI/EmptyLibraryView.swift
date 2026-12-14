// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Empty state shared by the main window and future onboarding surfaces.
public struct EmptyLibraryView: View {
    private let onCreate: () -> Void

    public init(onCreate: @escaping () -> Void = {}) {
        self.onCreate = onCreate
    }

    public var body: some View {
        ContentUnavailableView {
            Label("还没有虚拟机", systemImage: "desktopcomputer")
        } description: {
            Text("用 Windows 11 安装镜像创建第一台虚拟机。")
        } actions: {
            Button("新建虚拟机…", action: onCreate)
        }
    }
}
