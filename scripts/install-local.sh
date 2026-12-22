#!/bin/zsh
# Builds a release copy and installs it for this user, without an Apple developer account.
# Usage: scripts/install-local.sh [destination folder, default ~/Applications]
set -euo pipefail

cd "${0:A:h}/.."
destination="${1:-$HOME/Applications}"
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT

xcodebuild -quiet -project DashcamStitcher.xcodeproj -scheme DashcamStitcher -configuration Release \
    -destination 'platform=macOS' -derivedDataPath "$build" build

app="$destination/Dashcam Stitcher.app"
mkdir -p "$destination"
rm -rf "$app"
ditto "$build/Build/Products/Release/DashcamStitcher.app" "$app"
touch "$app" # Makes macOS refresh the icon.
echo "Installed $app"
