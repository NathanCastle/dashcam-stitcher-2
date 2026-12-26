#!/bin/bash
# Builds a release copy for Apple silicon and Intel, and packs it in a disk image to drag into Applications.
#   scripts/make-dmg.sh          signed and notarized, with a Sparkle feed in .build/release/updates. See RELEASING.md.
#   scripts/make-dmg.sh --local  without a developer account, for trying the disk image on this Mac
# Finder arranges the window, so it opens briefly, and macOS may ask to let the terminal control Finder.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh

case "${1:-}" in
  --local) local_only=1 ;;
  "") local_only= ;;
  *) fail "unknown option $1" ;;
esac

volume="Dashcam Stitcher"
mount="/Volumes/$volume"
[ ! -e "$mount" ] || fail "eject “$volume” first"
temp=$(mktemp -d)
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true; rm -rf "$temp"' EXIT
version=$(setting MARKETING_VERSION)
notes=release-notes/$version.md
mkdir -p dist

if [ -n "$local_only" ]; then
  # The base entitlements would let a debugger attach, which only development builds need.
  xcodebuild -quiet -project DashcamStitcher.xcodeproj -scheme DashcamStitcher -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$temp/build" -clonedSourcePackagesDirPath "$packages" \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
  app=$temp/build/Build/Products/Release/DashcamStitcher.app
  image=dist/Dashcam-Stitcher-$version-local.dmg
else
  # Fail now rather than after the build.
  [ -f "$notes" ] || fail "write $notes first"
  find_team
  xcrun notarytool history --keychain-profile "$profile" >/dev/null ||
    fail "notarytool can't use the saved login \"$profile\". See RELEASING.md."
  archive_and_export DashcamStitcher developer-id "$work"
  app=$work/export/DashcamStitcher.app
  image=dist/Dashcam-Stitcher-$version.dmg
fi
codesign --verify --deep --strict "$app"

mkdir -p "$temp/disk/.background"
ditto "$app" "$temp/disk/Dashcam Stitcher.app"
ln -s /Applications "$temp/disk/Applications"
swift scripts/dmg/background.swift "$temp/1x.png" 1
swift scripts/dmg/background.swift "$temp/2x.png" 2
tiffutil -cathidpicheck "$temp/1x.png" "$temp/2x.png" -out "$temp/disk/.background/background.tiff" 2>/dev/null

hdiutil create -quiet -volname "$volume" -srcfolder "$temp/disk" -fs HFS+ -format UDRW "$temp/draft.dmg"
hdiutil attach -quiet -readwrite -noverify -noautoopen "$temp/draft.dmg"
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
rm -f "$image"
hdiutil convert -quiet "$temp/draft.dmg" -format UDZO -imagekey zlib-level=9 -o "$image"

if [ -n "$local_only" ]; then
  echo "Made $image (not signed by a developer account: don't release this one)"
  exit
fi

codesign --sign "$identity" --timestamp "$image"
result=$(xcrun notarytool submit "$image" --keychain-profile "$profile" --wait --output-format json)
if [ "$(plutil -extract status raw - <<<"$result")" != Accepted ]; then
  xcrun notarytool log "$(plutil -extract id raw - <<<"$result")" --keychain-profile "$profile" >&2 || true
  fail "Apple rejected the disk image"
fi
xcrun stapler staple -q "$image"
spctl --assess --type open --context context:primary-signature --verbose "$image"
spctl --assess --type execute --verbose "$app"

# After stapling, because the feed records the final file's size and signature.
updates=$work/updates
mkdir "$updates"
cp "$image" "$updates/"
cp "$notes" "$updates/$(basename "$image" .dmg).md"
"$sparkle/generate_appcast" --embed-release-notes \
  --download-url-prefix "https://github.com/NathanCastle/dashcam-stitcher-2/releases/download/$version/" \
  --link https://nathancastle.github.io/dashcam-stitcher-2/ "$updates"
grep -q 'sparkle:edSignature' "$updates/appcast.xml" || fail "the feed isn't signed"
echo "Made $image and $updates/appcast.xml"
