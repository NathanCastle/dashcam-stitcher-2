#!/bin/zsh
# Builds a release copy for Apple silicon and Intel, and packs it in a disk image to drag into Applications.
# Finder arranges the window, so it opens briefly, and macOS may ask to let the terminal control Finder.
# Usage: scripts/make-dmg.sh [destination folder, default dist]
set -euo pipefail

cd "${0:A:h}/.."
mkdir -p "${1:-dist}"
destination="${${1:-dist}:A}"
work="$(mktemp -d)"
volume="Dashcam Stitcher"
mount="/Volumes/$volume"
[[ ! -e "$mount" ]] || { echo "Eject “$volume” first." >&2; exit 1; }
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rm -rf "$work"' EXIT

# The base entitlements would let a debugger attach, which only development builds need.
xcodebuild -quiet -project DashcamStitcher.xcodeproj -scheme DashcamStitcher -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/build" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
app="$work/build/Build/Products/Release/DashcamStitcher.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"

mkdir -p "$work/disk/.background"
ditto "$app" "$work/disk/Dashcam Stitcher.app"
ln -s /Applications "$work/disk/Applications"
swift scripts/dmg/background.swift "$work/1x.png" 1
swift scripts/dmg/background.swift "$work/2x.png" 2
tiffutil -cathidpicheck "$work/1x.png" "$work/2x.png" -out "$work/disk/.background/background.tiff" 2>/dev/null

hdiutil create -quiet -volname "$volume" -srcfolder "$work/disk" -fs HFS+ -format UDRW "$work/draft.dmg"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$work/draft.dmg"
osascript <<END
tell application "Finder"
    tell disk "$volume"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set bounds of container window to {200, 120, 840, 548}
        set options to icon view options of container window
        set arrangement of options to not arranged
        set icon size of options to 112
        set text size of options to 14
        set background picture of options to file ".background:background.tiff"
        set position of item "Dashcam Stitcher.app" to {170, 200}
        set position of item "Applications" to {470, 200}
        update without registering applications
        delay 2
        close
    end tell
end tell
END
sync
hdiutil detach -quiet "$mount"

image="$destination/Dashcam-Stitcher-$version.dmg"
rm -f "$image"
hdiutil convert -quiet "$work/draft.dmg" -format UDZO -imagekey zlib-level=9 -o "$image"
echo "Made $image"
