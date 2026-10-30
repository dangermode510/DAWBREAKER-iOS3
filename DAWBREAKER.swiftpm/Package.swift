// swift-tools-version: 5.9
// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.

import PackageDescription
import AppleProductTypes

// DAWBREAKER runs on iPad only, iPadOS 16.0 and every later version (same floor as MS26).
let package = Package(
    name: "DAWBREAKER",
    platforms: [
        .iOS("16.0")
    ],
    products: [
        .iOSApplication(
            name: "DAWBREAKER",
            targets: ["AppModule"],
            bundleIdentifier: "com.tabdanger.DAWBREAKER",
            displayVersion: "0.1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .mixer),
            accentColor: .presetColor(.orange),
            supportedDeviceFamilies: [.pad],
            supportedInterfaceOrientations: [
                .landscapeRight,
                .landscapeLeft
            ],
            appCategory: .music,
            additionalInfoPlistContentFilePath: "Info.plist"
        )
    ],
    dependencies: [
        // Lock-free shared memory for the stock plug-ins (Red Clip's SharedMemory).
        .package(url: "https://github.com/apple/swift-atomics.git", "1.2.0"..<"2.0.0")
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            dependencies: [
                .product(name: "Atomics", package: "swift-atomics")
            ],
            path: ".",
            exclude: [
                "CODE_GUIDE.md",
                "Info.plist",
                "Stock/RedClip/PORT_NOTES.md",
                "Stock/ConsoleE/PORT_NOTES.md",
                "Stock/MS26/PORT_NOTES.md",
                "Stock/BreakBoss/PORT_NOTES.md"
            ],
            resources: [.process("Resources")]
        )
    ]
)
