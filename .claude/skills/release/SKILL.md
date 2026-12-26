---
name: release
description: Release a new version of Dashcam Stitcher as a notarized disk image with a Sparkle update.
argument-hint: "[version]"
disable-model-invocation: true
---

Release Dashcam Stitcher $ARGUMENTS. `scripts/release.sh` does the mechanical steps in a safe order, so use it instead of running them by hand. RELEASING.md explains the process and has a Troubleshooting section.

## 1. Prepare

1. Look at `git status`, the current branch, and everything since the last tag: `git log` and `git diff` from `git describe --tags --abbrev=0`. If there are uncommitted changes, ask whether they belong in this release.
2. Choose the version, unless one was given. It's the release date, without leading zeros, such as `2027.1.5`. If that's already released, use the next day's: Apple allows only three numbers.
3. Bring `release-notes/next.md` up to date: a one-line summary, then `- ` items, then a closing paragraph if people need to do something.
   - Write for people who use the app: what changed for them, not how. Leave out internal changes, and anything added and removed since the last release.
   - Check each claim against the code or a measurement.
   - Mention anything they will notice when upgrading, such as a new permission prompt.
   - Match the voice of the earlier notes: plain and friendly.
4. If controls changed, check that the matching help pages in `DashcamStitcher/DashcamStitcher.help/` did too, and that `scripts/index-help.sh` was run after them.
5. Show the user the version and notes, and wait for their approval. Then:
   - Commit any work that belongs in the release.
   - If it's on another branch, such as `release/next`, bring it to `main` with `git switch main` and `git merge --ff-only <branch>`. If that can't fast-forward, ask.
   - Run `scripts/release.sh prepare <version>` and commit the result as `Release <version>: <summary>`.
   - Don't push. Pushing `main` updates the website.

## 2. Build

Tell the user that macOS may ask for access to their signing keys, and that a Finder window will open briefly. Then run `scripts/release.sh build` in the background. It checks everything first, and publishes nothing. If a check fails, fix the cause rather than working around the check.

## 3. Let the user try it

Give them the path to the disk image and ask them to:

- Install it and open some footage.
- Play it, make an edit, and export a short video.
- Try whatever this release changed.

If the update process itself changed (Sparkle, signing, entitlements, or the bundle ID), or no release has been updated by Sparkle yet, also test an update from the previous version, as described in RELEASING.md. The first release with Sparkle has no such version, so skip it there.

**Stop here until the user says to publish.** Approving the notes isn't approval to publish. If anything changes after the build, commit it and build again.

## 4. Publish

Run `scripts/release.sh publish`. If it stops partway, fix the cause and run it again: it picks up where it left off. Never replace the disk image on a published release, because the feed holds its signature. Ship a fix as a new version.

Finish with the release link, and suggest checking for updates from the previous version.
