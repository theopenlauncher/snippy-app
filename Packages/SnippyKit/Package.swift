// swift-tools-version: 6.0
// Snippy — free, open-source screenshot tool for macOS.
// SPDX-License-Identifier: GPL-3.0-or-later

import PackageDescription

let package = Package(
    name: "SnippyKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SnippyCore", targets: ["SnippyCore"]),
        .library(name: "SnippyDesign", targets: ["SnippyDesign"]),
    ],
    targets: [
        // Pure logic. No AppKit / SwiftUI so it stays deterministic and testable.
        .target(name: "SnippyCore"),
        // Design tokens and reusable SwiftUI components (see DESIGN.md).
        .target(name: "SnippyDesign", dependencies: ["SnippyCore"]),
        .testTarget(name: "SnippyCoreTests", dependencies: ["SnippyCore"]),
    ]
)
