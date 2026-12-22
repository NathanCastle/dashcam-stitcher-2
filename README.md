# Dashcam Stitcher

A native app that stitches one-minute dashcam clips into one continuous video.
It's a rebuild of the Tauri-based [dashcam-stitcher](https://github.com/NathanCastle/dashcam-stitcher).

macOS is the first target. The same app target builds for iPhone and iPad, but hasn't been tested on them.

## Try it

```sh
scripts/install-local.sh
```

This builds a release copy into `~/Applications`. It needs Xcode 26 or later, but no developer account.
Without one, macOS may ask for card access again after each install.

To debug in VS Code, press F5. The “example footage” configuration opens `example_footage/` without the file picker.

## Layout

- `DashcamStitcher/`: the SwiftUI app. Files added here join the target automatically.
- `Packages/DashcamCore/`: everything that works without a UI.
  - `DashcamCore`: filename parsing, pairing, the edit model, and the render plan.
  - `DashcamMedia`: scanning, thumbnails, compositing, and export, using AVFoundation.
- `example_footage/`: local sample clips, ignored by git because they are large and show GPS locations.

## How it works

- **Footage stays where it is.** Preview and export read the original files, so the card must stay connected.
- **Clips pair by time, not name.** In `121826_155741_261218_115741_013812A.MP4`, the first timestamp is UTC,
  the second is the camera's local time, and the counter differs between A and B.
- **An edit is a list of segments.** Each has a range of footage and its own settings. A duplicate is another
  segment with the same range.
- **Preview and export share one `RenderPlan`**, so they can't disagree.
- **There is one edit at a time.** It saves itself and reopens at launch. There is no project library, because
  dashcams overwrite old footage.

## Tests

```sh
swift test --package-path Packages/DashcamCore
```

The media tests generate small clips, export them, and check the pixels.

In a debug build without the sandbox (`ENABLE_APP_SANDBOX=NO`), `-openFootage <folder>` skips the file picker.
