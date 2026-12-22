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
            bundleIdentifier: "com.tabdnger.dawbreaker",
            // TestFlight builds use only the first number here: version = <first>.<build>.0
            // (build 68 → 0.68.0, xcode/generate.py). Raise it to 1 for the 1.0 release.
            displayVersion: "0.1.0",
            bundleVersion: "1",
            appIcon: .asset("AppIcon"),
            accentColor: .presetColor(.orange),
            supportedDeviceFamilies: [.pad],
            // All four: the window is resizable (Stage Manager, external displays, Split View),
            // and a resizable iPad app must list every orientation (Info.plist explains). The app
            // itself turns only between the two landscapes (LandscapeOnly, DAWBREAKERApp.swift).
            supportedInterfaceOrientations: [
                .landscapeRight,
                .landscapeLeft,
                .portrait,
                .portraitUpsideDown
            ],
            appCategory: .music,
            additionalInfoPlistContentFilePath: "Info.plist"
        )
    ],
    dependencies: [
        // Lock-free shared memory for the stock plug-ins (Red Clip's SharedMemory).
        .package(url: "https://github.com/apple/swift-atomics.git", "1.3.1"..<"2.0.0"),
        .package(path: "Vendor/YouTubeKit")
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            dependencies: [
                .product(name: "Atomics", package: "swift-atomics"),
                .product(name: "YouTubeKit", package: "YouTubeKit"),
                "DAWNative"
            ],
            path: ".",
            exclude: [
                "CODE_GUIDE.md",
                "Vendor",
                "Native",      // its own C++ target below
                "Info.plist",
                "Stock/RedClip/PORT_NOTES.md",
                "Stock/ConsoleE/PORT_NOTES.md",
                "Stock/MS26/PORT_NOTES.md",
                "Stock/BreakBoss/PORT_NOTES.md"
            ],
            resources: [.process("Resources")]
        ),
        // The native C++ audio core (docs/ARCHITECTURE_MIGRATION.md). C++ needs Xcode: the app no
        // longer builds in Swift Playgrounds. The Xcode build (xcode/generate.py) compiles the same
        // files into the app target with DAWNative.h as its bridging header.
        .target(
            name: "DAWNative",
            path: "Native",
            publicHeadersPath: ".",
            cxxSettings: [.unsafeFlags(["-fno-exceptions", "-fno-rtti"])]
        )
    ],
    cxxLanguageStandard: .cxx20
)
