"""See check.sh."""
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import shutil

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(ROOT, "DAWBREAKER.swiftpm")
failures = []


def check(ok, message):
    print(("ok   " if ok else "FAIL ") + message)
    if not ok:
        failures.append(message)


def read(*parts):
    with open(os.path.join(*parts), encoding="utf-8") as handle:
        return handle.read()


extra = plistlib.loads(read(APP, "Info.plist").encode())
check("UIRequiresFullScreen" not in extra, "Info.plist: no UIRequiresFullScreen (the window resizes and fills an external display)")

package = read(APP, "Package.swift")
block = re.search(r"supportedInterfaceOrientations:\s*\[(.*?)\]", package, re.S)
orientations = set(re.findall(r"\.(\w+)", block.group(1))) if block else set()
check(orientations == {"landscapeRight", "landscapeLeft", "portrait", "portraitUpsideDown"},
      f"Package.swift: all four orientations (got {sorted(orientations)})")

# The Xcode build's Info.plist, made the way Codemagic makes it (into a scratch copy of xcode/).
work = tempfile.mkdtemp()
try:
    os.makedirs(os.path.join(work, "xcode"))
    shutil.copy(os.path.join(ROOT, "xcode", "generate.py"), os.path.join(work, "xcode"))
    os.symlink(APP, os.path.join(work, "DAWBREAKER.swiftpm"))
    subprocess.run([sys.executable, os.path.join(work, "xcode", "generate.py")], check=True, stdout=subprocess.DEVNULL)
    with open(os.path.join(work, "xcode", "build", "App-Info.plist"), "rb") as handle:
        built = plistlib.load(handle)
finally:
    shutil.rmtree(work, ignore_errors=True)
check("UIRequiresFullScreen" not in built, "Xcode build Info.plist: no UIRequiresFullScreen")
check(set(built.get("UISupportedInterfaceOrientations~ipad", [])) == {
    "UIInterfaceOrientationLandscapeRight", "UIInterfaceOrientationLandscapeLeft",
    "UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown"},
    "Xcode build Info.plist: all four iPad orientations")
check(built.get("UIApplicationSceneManifest", {}).get("UIApplicationSupportsMultipleScenes") is True,
      "Xcode build Info.plist: scenes (Stage Manager windows) supported")

screen_size = re.compile(r"UIScreen\.main\.(bounds|nativeBounds|fixedCoordinateSpace|coordinateSpace)")
offenders = []
for folder, _, files in os.walk(APP):
    if os.sep + "Tests" in folder or os.sep + "." in folder:
        continue
    for name in files:
        if name.endswith(".swift"):
            for n, line in enumerate(read(folder, name).splitlines(), 1):
                code = line.split("//")[0]
                if screen_size.search(code):
                    offenders.append(f"{os.path.relpath(os.path.join(folder, name), APP)}:{n}")
check(not offenders, "no layout sized from the iPad's screen (UIScreen.main bounds)" + (": " + ", ".join(offenders) if offenders else ""))

root = read(APP, "UI", "RootView.swift")
surface = read(APP, "UI", "PlaySurfaceView.swift")
stack = read(APP, "UI", "FloatingWindowStack.swift")
check("PlaySurfaceLayer().zIndex" in stack
      and "PlaySurfaceWindowGeometry.clamp(session.playSurfaceFrame ?? PlaySurfaceWindowGeometry.defaultFrame(in: geo.size), in: geo.size)" in surface
      and "WindowFrames.dragged($0, handle: $1, by: $2, in: geo.size, minimum: PlaySurfaceWindowGeometry.minimumSize)" in surface
      and "ended: { session.playSurfaceFrame = $0 }" in surface
      and "playSurfaceHeight: 0" in root and ".readWindowHeight($windowHeight)" in root,
      "floating Play Surface default, restore and drag share live workspace geometry without a reserved dock")
tracks = read(APP, "UI", "TracksAreaView.swift")
check("func shownRows(viewHeight: CGFloat, pageTop: Double)" in tracks
      and "shownRows(viewHeight: geo.size.height, pageTop: page.anchorY)" in tracks
      and "shownRows(viewHeight: size.height, pageTop: page.anchorY)" in tracks,
      "Tracks headers and lanes use their own viewport and matching page anchor")
check("struct WindowHeightReader" in read(APP, "UI", "ShellBars.swift"), "WindowHeightReader exists")

app = read(APP, "DAWBREAKERApp.swift")
check("@UIApplicationDelegateAdaptor(LandscapeOnly.self)" in app
      and "static let orientations: UIInterfaceOrientationMask = .landscape" in app
      and "supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask" in app,
      "app turns only between the two landscapes (LandscapeOnly)")

print(f"\n{'FAILED' if failures else 'PASSED'}: {len(failures)} failure(s)")
sys.exit(1 if failures else 0)
