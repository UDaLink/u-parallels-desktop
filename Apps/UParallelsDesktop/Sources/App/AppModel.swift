// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import UPCore

@MainActor
@Observable
final class AppModel {
    let library: VMLibrary
    private(set) var configurations: [VMConfiguration] = []
    private(set) var loadError: String?

    init(libraryURL: URL = AppPaths.defaultLibraryURL) {
        self.library = VMLibrary(rootURL: libraryURL)
        reload()
    }

    func reload() {
        do {
            configurations = try library.configurations()
            loadError = nil
        } catch {
            configurations = []
            loadError = error.localizedDescription
        }
    }
}
