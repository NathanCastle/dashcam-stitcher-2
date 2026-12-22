# Dashcam Stitcher

A native app that stitches dashcam clips into one continuous video.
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
- **Clips pair by time.** The counters in filenames can differ between cameras.
- **An edit is a list of segments.** Each has a range of footage and its own settings. A duplicate is another
  segment with the same range.
- **Preview and export share one `RenderPlan`**, so they can't disagree.
- **Blur Stamp covers the time, location and logo** in the whole video, including the mini view. Its regions belong to
  each camera's picture, so they follow layout changes. The defaults in `StampBlur` were measured on Miofive S1 footage;
  other footage gets a strip along the bottom.
- **Text, blurs and blocks belong to a segment.** `EffectCompositor` draws them and the stamp blur. Without any of these,
  AVFoundation's own compositor is used.
- **There is one edit at a time.** It saves itself and reopens at launch. There is no project library, because
  dashcams overwrite old footage.

## Supported footage

Only the Miofive S1 has been tested with real footage. The rest follows published examples of other brands' names.

- **Names:** any date and time in a filename is read, then a camera marker such as `F`, `_NR`, `B` or `left_repeater`.
  `ClipNameTests` lists the known conventions. To support another one, add its name there first.
  - The Miofive's `121826_155741_261218_115741_013812A.MP4` is UTC, then the camera's local time.
- **Folders:** `Front`, `Rear`, `Cabin` and similar name the camera when the filename doesn't. Clips in a parking folder are
  listed separately and not selected at first.
- **Names with no date**, such as Garmin's, use the date inside the file. They're ignored if other clips have dated names.
- **Cameras:** any number at once. One fills the frame and another can be the mini view.
- **Clip length:** measured from a few of the largest clips.
- **Files:** MP4, MOV, TS, and AVI if macOS can play it. Export is always 16:9 at 30 fps.

## Tests

```sh
swift test --package-path Packages/DashcamCore
```

The media tests generate small clips, export them, and check the pixels. If `example_footage/` exists, they import it too.

In a debug build without the sandbox (`ENABLE_APP_SANDBOX=NO`), `-openFootage <folder>` skips the file picker.
