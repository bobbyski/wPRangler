// swift-tools-version: 6.0
// SPDX-License-Identifier: MIT

import PackageDescription

let package = Package(
    name: "wPRangler",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(
            name: "WPRanglerCore",
            targets: ["WPRanglerCore"]
        ),
        .library(
            name: "WPRanglerUI",
            targets: ["WPRanglerUI"]
        )
    ],
    dependencies: [
        // Strictly empty: Apple first-party frameworks only.
    ],
    targets: [
        .target(
            name: "WPRanglerCore",
            dependencies: [],
            path: "Sources/WPRanglerCore"
        ),
        .target(
            name: "WPRanglerUI",
            dependencies: ["WPRanglerCore"],
            path: "Sources/WPRanglerUI"
        ),
        .testTarget(
            name: "WPRanglerCoreTests",
            dependencies: ["WPRanglerCore"],
            path: "Tests/WPRanglerCoreTests"
        )
    ]
)
