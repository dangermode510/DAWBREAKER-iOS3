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
    targets: [
        .executableTarget(
            name: "AppModule",
            path: ".",
            exclude: [
                "CODE_GUIDE.md",
                "Info.plist"
            ]
        )
    ]
)
