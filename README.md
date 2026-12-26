# Dashcam Stitcher

A beautiful app for mac that helps you quickly and easily convert many 1-minute long clips from a dashcam into a useful video.

<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Dashcam Stitcher icon">
</p>

![Screenshot of the app showing a video editing session](./docs/images/editor.webp)

It is built in SwiftUI and depends heavily on Apple's native AVFoundation frameworks. It integrates AI features to enhance video quality, help you find interesting parts of the video, and search a transcript to mute anything you'd rather leave out.

You can see the marketing page here: [Dashcam Stitcher Website](https://github.com/NathanCastle/dashcam-stitcher-2).

macOS is the first target. There are two app targets with the same code: `DashcamStitcher`, for direct download, updates itself with [Sparkle](https://sparkle-project.org). `DashcamStitcher App Store` leaves that out. It also builds for iPhone and iPad, but hasn't been tested on them.

Key features:

- 🎥 **Multiple cameras:** matched up by time. Fill the frame with one and put another in the corner.
- ✂️ **Simple editing:** split, merge, duplicate, hide or mute, with undo and a right-click menu on the timeline.
- ✨ **Enhance:** richer color and contrast, kept even across a whole drive.
- 📐 **Straighten:** undoes the bend of a wide lens. Miofive S1 only for now.
- 💬 **Transcript:** search for what was said, jump to it, or mute it.
- ⛰️ **Rough driving:** marks bumpy trail sections under the timeline.
- 💧 **Water detection:** marks water crossings. Needs macOS 27 with Apple Intelligence.
- 🙈 **Privacy tools:** blur or crop out the printed time and location, and add your own blurs, blocks and text.
- 🔒 **On your Mac:** nothing is uploaded, and your original clips are never changed.
- ⌨️ **Keyboard shortcuts:** for every key function. Rest the pointer on a button above the timeline to see its keys.
- 💡 **Built-in help:** a step-by-step tutorial and searchable guide that open in the Tips app.
- 📤 **Export:** 16:9 HEVC video at 30 fps, ready for YouTube.

## Try it

If you are a VS Code user, you can use the F5 debug experience to launch the app, or the Test Explorer to run the tests.

Otherwise:

```sh
scripts/install-local.sh
```

This builds a release copy into `~/Applications`. It needs Xcode 26 or later, but no developer account.
Without one, macOS may ask for card access again after each install.

`scripts/make-dmg.sh --local` makes a disk image to try, in `dist/`. [RELEASING.md](RELEASING.md) covers signed releases.

To debug in VS Code, press F5. The “example footage” configuration opens `example_footage/` without the file picker.

## Layout

New to the code? Start with [Getting started](Documentation/Getting-Started.md), then read the [architecture guide](Documentation/Architecture.md).

- `DashcamStitcher/`: the SwiftUI app. Files added here join the target automatically.
- `Packages/DashcamCore/`: everything that works without a UI.
  - `DashcamCore`: filename parsing, pairing, the edit model, the render plan, and placing the transcript.
  - `DashcamMedia`: scanning, thumbnails, compositing, transcribing, and export, using AVFoundation and Speech.
- `DashcamStitcher/DashcamStitcher.help/`: the Help Book. After changing a page, run `scripts/index-help.sh`. Its button names and
  pictures have to match the app, so check them when the controls change.
- `example_footage/`: local sample clips, ignored by git because they are large and show GPS locations.

## How it works

- **Footage stays where it is.** Preview and export read the original files, so the card must stay connected.
- **Clips pair by time.** The counters in filenames can differ between cameras.
- **An edit is a list of segments.** Each has a range of footage and its own settings. A duplicate is another
  segment with the same range.
- **Merging removes the split nearest the playhead.** The segment under the playhead keeps its settings and gains the
  other's annotations. Only footage that carries straight on can merge, so not duplicates or separate drives.
- **Preview and export share one `RenderPlan`**, so they can't disagree.
- **The time, location and logo can be blurred or cropped out** in the whole video, including the mini view. The regions
  belong to each camera's picture, so they follow layout changes. The defaults in `StampRemoval` were measured on Miofive
  S1 footage; other footage gets a strip along the bottom. Cropping keeps the largest 16:9 part without the stamp, which
  is about 86% of the width and height on the S1.
- **Enhance grades each camera once per drive.** `ColorMeter` measures a few stills across the drive and `ColorGrade`
  turns the levels into one colour table, so the picture never pulses. Dark footage gets a gentler version, which hasn't
  been tried on real night footage. Timeline stills keep their original colours.
- **Muting a transcript line splits around it.** Unmuting joins the pieces again if their other settings still match.
- **Straighten undoes the lens's fisheye bend** in the whole video. `Lens` treats it as an ideal fisheye, which needs one
  number per camera: 122° across for the S1's front camera and 97° for the rear, fitted to long edges in frames from many
  clips. Other dashcams' lenses aren't known, so the control is hidden for them. Straightening loses some of the sides and
  stretches what's near them; a lower strength does less of both. The stamp is blurred before straightening, and cropping
  takes the largest straightened part without it. Timeline stills stay as they were.
- **Apply to Rest copies cameras, mini view and sound** to every later segment. Hiding and annotations stay as they were,
  so it can't uncover something that was blurred.
- **The transcript is made on the device** by Apple's `SpeechAnalyzer`, from one microphone per moment. It's saved in
  `Transcript.json` by clip, so each clip is only heard once, and lines are placed on the timeline as the edit changes.
- **The action strip shows where the vehicle rocks, and where there's water.** It looks at one camera per moment, in the
  background, and saves the results by clip in `Action.json`.
  - The camera is fixed to the vehicle, so `MotionMeter` measures how much the picture turns and dips between frames with
    Vision. Vision's horizon detector isn't used because it rarely finds one in the woods.
  - Roads look much the same as rough ground, so only driving below about 15–25 mph counts. The speed comes from the GPS log
    in Miofive files. Without one, road driving can show up as action.
  - It shows changes in lean. A long, steady side slope doesn't show.
  - `WaterSpotter` shows Apple's on-device model a picture every 5 seconds. It needs macOS 27 with Apple Intelligence; the
    strip shows only movement without it. Mud and big rocks were tried too, but weren't reliable enough.
  - Expect about 12 seconds of measuring and 30 of looking per minute of trail on an Apple silicon Mac. Road clips are skipped.
- **Text, blurs and blocks belong to a segment.** `EffectCompositor` draws them, handles the stamp, enhances colours
  and straightens. Without any of these, AVFoundation's own compositor is used.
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
- **Late cameras:** a camera that starts after the others is matched by the time in its name, then lined up using the clips' real
  lengths. The Miofive's second camera starts 2 or 3 seconds late at every power-on, and its name says 3 or 4.
- **Files:** MP4, MOV, TS, and AVI if macOS can play it. Export is always 16:9 at 30 fps.

## Tests

```sh
swift test --package-path Packages/DashcamCore
```

The media tests generate small clips, export them, and check the pixels. If `example_footage/` exists, they import it too.
The speech test only checks anything on a Mac with the speech model installed.
Set `SHOW_ACTION` to clips' paths, separated by colons, to print what the action strip would find in them.

In a debug build without the sandbox (`ENABLE_APP_SANDBOX=NO`), `-openFootage <folder>` skips the file picker.

## Contributing

Bug reports and sample footage from other dashcams are very welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
