# Shared by the release scripts. Sourced from the repository root.
work=.build/release
packages=.build/packages
sparkle=$packages/artifacts/sparkle/Sparkle/bin
# A notarization login works for every app on the same developer account, so this one is shared with Wrinklerase.
profile=${NOTARY_PROFILE:-wrinklerase}

fail() { echo "error: $*" >&2; exit 1; }

# The project's value for a build setting, which every configuration must agree on.
setting() {
  local values
  values=$(sed -n "s/^[[:space:]]*$1 = \(.*\);/\1/p" DashcamStitcher.xcodeproj/project.pbxproj | sort -u)
  [ "$(wc -l <<<"$values")" -eq 1 ] && [ -n "$values" ] || fail "$1 isn't the same everywhere in the project"
  echo "$values"
}

# Sets `identity` and `team` from the Developer ID certificate in the keychain.
find_team() {
  local line
  line=$(security find-identity -v -p codesigning | grep 'Developer ID Application:' | head -1) ||
    fail "no Developer ID Application certificate in your keychain. See RELEASING.md."
  identity=$(awk '{print $2}' <<<"$line")
  team=$(sed -E 's/.*\(([A-Z0-9]{10})\)".*/\1/' <<<"$line")
}

# archive_and_export <scheme> <export method> <output directory>
archive_and_export() {
  local archive="$3/DashcamStitcher.xcarchive" options="$3/ExportOptions.plist"
  rm -rf "$3"
  mkdir -p "$3"
  xcodebuild -project DashcamStitcher.xcodeproj -scheme "$1" -configuration Release \
    -derivedDataPath "$3/build" -clonedSourcePackagesDirPath "$packages" \
    -destination 'generic/platform=macOS' -archivePath "$archive" -quiet -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Development" archive
  plutil -create xml1 "$options"
  plutil -insert method -string "$2" "$options"
  plutil -insert teamID -string "$team" "$options"
  plutil -insert signingStyle -string automatic "$options"
  plutil -insert destination -string export "$options"
  # Keep the build number from the project, which Sparkle also relies on.
  plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
  xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" \
    -exportPath "$3/export" -allowProvisioningUpdates -quiet
}
