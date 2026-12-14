// swift-tools-version: 6.0
// SPDX-License-Identifier: Apache-2.0

import PackageDescription

let package = Package(
    name: "UParallelsDesktop",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .library(name: "UPCore", targets: ["UPCore"]),
        .library(name: "UPUI", targets: ["UPUI"]),
        .executable(name: "upd", targets: ["upd"]),
    ],
    targets: [
        .target(
            name: "UPCore",
            resources: [.copy("Resources")]
        ),
        .target(name: "UPUI", dependencies: ["UPCore"]),
        .executableTarget(name: "upd", dependencies: ["UPCore"]),
        .testTarget(name: "UPCoreTests", dependencies: ["UPCore"]),
    ]
)
