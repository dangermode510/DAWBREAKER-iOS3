#!/usr/bin/env python3
"""Prepares the Xcode build (app only) from DAWBREAKER.swiftpm, for the Codemagic TestFlight
workflow. Run from the repository root on the build machine, then
`xcodegen generate --spec xcode/project.yml`.

Copies every Swift file, the native C++ core in Native/ and the Metal shaders in Graphics/ (keeping the folder layout) and the Resources folder into xcode/build/app,
writes the app's Info.plist (what Swift Playgrounds generates from Package.swift, plus the extra
keys in DAWBREAKER.swiftpm/Info.plist) and prints the version and build numbers for xcodebuild.

The version follows the build number: build 68 is version 0.68.0. Only the first number of
Package.swift's displayVersion is used (the major version, 0 until release); the middle number is
always the build, so version and build never drift apart and nobody has to remember a bump.
`python3 xcode/generate.py --version 68` prints that version alone (the Codemagic build-number step).
"""
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACKAGE_DIR = os.path.join(ROOT, "DAWBREAKER.swiftpm")
PACKAGE = os.path.join(PACKAGE_DIR, "Package.swift")
EXTRA = os.path.join(PACKAGE_DIR, "Info.plist")
OUT = os.path.join(ROOT, "xcode", "build")


def package_value(name):
    text = open(PACKAGE).read()
    match = re.search(name + r':\s*"([^"]*)"', text)
    if not match:
        sys.exit(f"Package.swift has no {name}")
    return match.group(1)


def marketing_version(build):
    """"<major>.<build>.0": the major from Package.swift's displayVersion, the build in the middle."""
    major = package_value("displayVersion").split(".")[0]
    if not major.isdigit() or not str(build).isdigit():
        sys.exit(f"Can't make a version from major '{major}' and build '{build}'")
    return f"{int(major)}.{int(build)}.0"


def source_commit():
    """The checked-out source revision, omitted for exports without a Git checkout."""
    try:
        revision = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT,
                                           stderr=subprocess.DEVNULL, timeout=5).decode().strip()
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return None
    return revision if re.fullmatch(r"[0-9a-f]{40}", revision) else None


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--version":
        print(marketing_version(sys.argv[2]))
        return
    build = os.environ.get("DAWBREAKER_BUILD") or package_value("bundleVersion")
    version = marketing_version(build)
    os.makedirs(OUT, exist_ok=True)

    sources = os.path.join(OUT, "app", "Sources")
    resources = os.path.join(OUT, "app", "Resources")
    shutil.rmtree(sources, ignore_errors=True)
    shutil.rmtree(resources, ignore_errors=True)
    for folder, dirs, files in os.walk(PACKAGE_DIR):
        rel = os.path.relpath(folder, PACKAGE_DIR)
        if rel == ".":
            dirs[:] = [d for d in dirs if d != "Vendor"]  # archived third-party source; not part of the app
        if rel == "Resources" or rel.startswith("Resources" + os.sep):
            continue
        if rel != "." and any(part.startswith(".") for part in rel.split(os.sep)):
            continue   # hidden folders (.build, .swiftpm)
        for name in files:
            # Native/ is the C++ audio core (C++20, its header is the bridging header).
            native = rel == "Native" and name.endswith((".cpp", ".h"))
            # Graphics/*.metal: the shared renderer's shaders, compiled into default.metallib.
            shaders = name.endswith(".metal")
            if (name.endswith(".swift") and name != "Package.swift") or native or shaders:
                target = os.path.join(sources, rel) if rel != "." else sources
                os.makedirs(target, exist_ok=True)
                shutil.copyfile(os.path.join(folder, name), os.path.join(target, name))
    shutil.copytree(os.path.join(PACKAGE_DIR, "Resources"), resources)
    # Use the same approved AppIcon catalog for Xcode and Swift Playgrounds.
    # Do not discard it in favor of the retired layered Record Button icon.
    # Package.swift's `accentColor: .presetColor(.orange)`.
    accent = os.path.join(resources, "Assets.xcassets", "__PresetAccentColor.colorset")
    os.makedirs(accent, exist_ok=True)
    with open(os.path.join(accent, "Contents.json"), "w") as handle:
        json.dump({"colors": [{"color": {"platform": "universal", "reference": "systemOrangeColor"}, "idiom": "universal"}],
                   "info": {"author": "xcode", "version": 1}}, handle, indent=2)

    # Package.swift's supportedInterfaceOrientations: all four (a resizable iPad window).
    orientations = ["UIInterfaceOrientationLandscapeRight", "UIInterfaceOrientationLandscapeLeft",
                    "UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown"]
    app = {
        "CFBundleDevelopmentRegion": "$(DEVELOPMENT_LANGUAGE)",
        "CFBundleExecutable": "$(EXECUTABLE_NAME)",
        "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleName": "$(PRODUCT_NAME)",
        "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "LSApplicationCategoryType": "public.app-category.music",
        "LSRequiresIPhoneOS": True,
        "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": True, "UISceneConfigurations": {}},
        "UIApplicationSupportsIndirectInputEvents": True,
        "UILaunchScreen": {"UILaunchScreen": {}},
        "UISupportedInterfaceOrientations~ipad": orientations,
    }
    with open(EXTRA, "rb") as handle:
        app.update(plistlib.load(handle))
    # Optional operator-owned LIVE Internet proof relay. No hostname/credentials shipped
    # by default; existing nearby sessions are independent. Validate before archiving.
    relay = os.environ.get("DAWBREAKER_LIVE_RELAY_URL", "")
    if relay:
        from urllib.parse import urlsplit
        parsed = urlsplit(relay)
        if (parsed.scheme != "wss" or not parsed.hostname or parsed.netloc != parsed.hostname
                or parsed.path not in ("", "/") or parsed.query or parsed.fragment):
            raise ValueError("DAWBREAKER_LIVE_RELAY_URL must be a bare wss://hostname, without credentials")
        app["LiveInternetRelayURL"] = "wss://" + parsed.hostname
    revision = source_commit()
    if revision:
        app["DAWBREAKERSourceCommit"] = revision
    with open(os.path.join(OUT, "App-Info.plist"), "wb") as handle:
        plistlib.dump(app, handle)
    print(f"MARKETING_VERSION={version}")
    print(f"CURRENT_PROJECT_VERSION={build}")


if __name__ == "__main__":
    main()
