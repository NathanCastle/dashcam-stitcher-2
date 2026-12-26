#!/bin/bash
# Releases the direct download. See RELEASING.md.
#   scripts/release.sh prepare <version>  set the version, raise the build number, and turn next.md into its notes
#   scripts/release.sh check              report anything that would block a release
#   scripts/release.sh build              test, then build the notarized disk image; publishes nothing
#   scripts/release.sh publish            publish the disk image that `build` made, then the update feed
# `publish` can be run again if it stops partway.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh

repo=NathanCastle/dashcam-stitcher-2
site=https://nathancastle.github.io/dashcam-stitcher-2
feed=docs/appcast.xml
built_commit=$work/commit

# feed_value <feed file> <element>
feed_value() { sed -n "s/.*<sparkle:$2>\(.*\)<\/sparkle:$2>.*/\1/p" "$1" | head -1; }

# Uncommitted changes, other than the feed, which `build` writes and `publish` commits.
changes() { git status --porcelain -- . ":!$feed"; }

version=$(setting MARKETING_VERSION)
build=$(setting CURRENT_PROJECT_VERSION)
notes=release-notes/$version.md
image=dist/Dashcam-Stitcher-$version.dmg

temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT

# limit <seconds> <command...>: stops the command and everything it started if it takes too long.
limit() {
  perl -e '$s = shift; $p = fork; if (!$p) { setpgrp; exec @ARGV; exit 127 }
    $SIG{ALRM} = sub { print STDERR "stopped after $s seconds\n"; kill "KILL", -$p; exit 124 };
    $SIG{INT} = $SIG{TERM} = sub { kill "KILL", -$p; exit 130 };
    alarm $s; waitpid $p, 0; exit($? ? 1 : 0)' "$@"
}

prepare() {
  local new=${1:-}
  [[ $new =~ ^[0-9]{4}\.[0-9]{1,2}\.[0-9]{1,2}$ ]] || fail "give the version as a date, such as 2027.1.15"
  [ "$new" != "$version" ] || fail "the project is already at $new"
  [ ! -e "release-notes/$new.md" ] || fail "release-notes/$new.md already exists"
  [ -f release-notes/next.md ] || fail "write release-notes/next.md first"
  sed -i '' -e "s/MARKETING_VERSION = .*;/MARKETING_VERSION = $new;/" \
    -e "s/CURRENT_PROJECT_VERSION = .*;/CURRENT_PROJECT_VERSION = $((build + 1));/" \
    DashcamStitcher.xcodeproj/project.pbxproj
  mv release-notes/next.md "release-notes/$new.md"
  scripts/site-notes.py
  echo "Now $new (build $((build + 1))). Check release-notes/$new.md, then commit."
}

check() {
  local problems=0 live
  problem() { echo "  ✗ $*"; problems=$((problems + 1)); }
  echo "Checking $version (build $build)"

  security find-identity -v -p codesigning | grep -q 'Developer ID Application:' ||
    problem "no valid Developer ID certificate. See Troubleshooting in RELEASING.md."
  xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1 ||
    problem "notarytool can't sign in with the saved login \"$profile\""
  if gh auth status >/dev/null 2>&1; then
    ! gh release view "$version" --repo "$repo" >/dev/null 2>&1 || problem "$version is already released"
  else
    problem "gh isn't signed in to GitHub"
  fi

  [ "$(git branch --show-current)" = main ] || problem "not on main"
  if git fetch -q origin main; then
    git merge-base --is-ancestor origin/main HEAD || problem "origin/main has commits that aren't here"
    if ! git cat-file -e "origin/main:$feed" 2>/dev/null; then
      live=1 # Nothing has a feed yet. Every release before the first one was build 1.
    elif curl -sSfL -o "$temp/live.xml" "$site/appcast.xml"; then
      live=$(feed_value "$temp/live.xml" version)
    else
      live=
    fi
    [ -n "$live" ] && [ "$build" -gt "$live" ] ||
      problem "CURRENT_PROJECT_VERSION is $build, but must be higher than the last release's (${live:-unknown})"
  else
    problem "can't fetch from GitHub"
  fi

  [ -z "$(changes)" ] || problem "there are uncommitted changes"
  [ -f "$notes" ] || problem "$notes is missing"
  [ ! -e release-notes/next.md ] || problem "release-notes/next.md is left over. Move its notes into $notes."
  scripts/site-notes.py --check || problem "the website's release notes aren't ready"

  [ "$problems" -eq 0 ] || fail "$problems to fix before releasing"
  echo "  ✓ Ready"
}

build() {
  check
  echo "Testing"
  # Apple's video encoder sometimes stalls forever in the media tests, which normally take under a minute.
  limit 180 swift test --quiet --package-path Packages/DashcamCore ||
    fail "the tests failed, or took over 3 minutes. If they stalled, build again."
  echo "Building and notarizing"
  scripts/make-dmg.sh
  cp "$work/updates/appcast.xml" "$feed"
  [ -z "$(changes)" ] || fail "files changed during the build. Commit or undo them, then build again."
  git rev-parse HEAD >"$built_commit"
  echo
  echo "Not published yet. Try the app in $image, then run: scripts/release.sh publish"
}

# Refuses to publish anything but the disk image that was built, and tried, from this commit.
verify_build() {
  local commit signature
  [ -f "$built_commit" ] && [ -f "$image" ] || fail "nothing to publish. Run scripts/release.sh build first."
  commit=$(cat "$built_commit")
  [ "$(git branch --show-current)" = main ] || fail "not on main"
  [ -z "$(changes)" ] || fail "there are uncommitted changes"
  # The commit that publishes the feed is the only one allowed on top.
  git merge-base --is-ancestor "$commit" HEAD && git diff --quiet "$commit" HEAD -- . ":!$feed" ||
    fail "the source changed since the disk image was built. Build again."
  [ "$(feed_value "$feed" version)" = "$build" ] && [ "$(feed_value "$feed" shortVersionString)" = "$version" ] ||
    fail "$feed isn't for $version (build $build)"
  signature=$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$feed" | head -1)
  "$sparkle/sign_update" --verify "$image" "$signature" || fail "$feed doesn't match the disk image"
  xcrun stapler validate -q "$image" || fail "the disk image isn't notarized"
}

# The feed goes last because it is what offers the update to people.
publish() {
  verify_build
  local commit attempt name
  commit=$(cat "$built_commit")
  name=$(basename "$image")

  echo "Pushing the source"
  git push -q origin "${commit}:refs/heads/main" 2>"$temp/push" || {
    # Already pushed, along with the feed, by an earlier run.
    git fetch -q origin main
    git merge-base --is-ancestor "$commit" origin/main || { cat "$temp/push" >&2; fail "couldn't push"; }
  }

  if gh release view "$version" --repo "$repo" >/dev/null 2>&1; then
    echo "$version already exists"
  else
    echo "Creating the release"
    cat "$notes" - >"$temp/notes.md" <<END

## Install

Download \`$name\` below, open it, and drag the app onto the Applications folder. If you have an earlier version, quit it first and choose **Replace**.

Needs macOS 26 or later, on Apple silicon or Intel.
END
    gh release create "$version" "$image" --repo "$repo" --title "Dashcam Stitcher $version" \
      --notes-file "$temp/notes.md" --target "$commit"
  fi

  echo "Checking the public download"
  curl -sSfL --retry 5 --retry-all-errors --retry-delay 3 -o "$temp/public.dmg" \
    "https://github.com/$repo/releases/download/$version/$name"
  cmp "$temp/public.dmg" "$image" ||
    fail "the public disk image isn't the one that was built. The update feed was not published."

  echo "Publishing the update feed"
  if [ -n "$(git status --porcelain -- "$feed")" ]; then
    git add "$feed"
    git commit -q -m "Publish the $version update feed" -- "$feed"
  fi
  git push -q origin main

  for attempt in $(seq 45); do
    if curl -sfL -o "$temp/live.xml" "$site/appcast.xml" && cmp -s "$temp/live.xml" "$feed"; then
      echo "Dashcam Stitcher $version is live: https://github.com/$repo/releases/tag/$version"
      return
    fi
    sleep 4
  done
  fail "the feed is pushed, but isn't live yet. Check the repository's Pages deployment, then run publish again."
}

case "${1:-}" in
  prepare | check | build | publish) "$@" ;;
  *) sed -n '2,7s/^# *//p' "$0" >&2; exit 2 ;;
esac
