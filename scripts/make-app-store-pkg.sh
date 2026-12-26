#!/bin/bash
# Builds .build/app-store/export/DashcamStitcher.pkg for App Store Connect. See RELEASING.md.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh

out=.build/app-store
find_team
archive_and_export "DashcamStitcher App Store" app-store-connect "$out"

app=$out/DashcamStitcher.xcarchive/Products/Applications/DashcamStitcher.app
[ ! -e "$app/Contents/Frameworks/Sparkle.framework" ] || fail "the App Store build contains Sparkle"
ls "$out"/export/*.pkg
echo "Upload it with the Transporter app from the Mac App Store."
