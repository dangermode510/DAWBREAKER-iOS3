#!/bin/sh
# The app's window is resizable and every size comes from the window, never the iPad's screen,
# so it fills an external display under Stage Manager (and Split View, any window size):
#   1. Info.plist has no UIRequiresFullScreen (it boxed the app at the iPad screen's size).
#   2. All four orientations in Package.swift and in the Xcode build's Info.plist (xcode/generate.py),
#      which App Store Connect requires of a resizable iPad app (error 90474).
#   3. No layout reads UIScreen.main's bounds or size (the iPad's own screen, not the window's).
#   4. The Tracks area's drawn rows and Play Surfaces' height follow the window's own height.
#   5. The app turns only between the two landscapes (LandscapeOnly app delegate, .landscape).
# Usage: tools/windowsize/check.sh
here=$(cd "$(dirname "$0")" && pwd)
exec python3 "$here/check.py"
