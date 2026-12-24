# Contributing

Thanks for helping! You don’t need to write code. Bug reports and sample footage from other dashcams are the most useful things you can send.

Everything goes through [GitHub issues](https://github.com/NathanCastle/dashcam-stitcher-2/issues).

## Report a bug

Please report anything that’s broken, confusing or slow, even if it’s small. [Open an issue](https://github.com/NathanCastle/dashcam-stitcher-2/issues/new) and include:

- What you did, what you expected, and what happened instead
- The app version, from **Dashcam Stitcher → About Dashcam Stitcher**
- Your macOS version and whether your Mac has Apple silicon or Intel
- Your dashcam’s make and model
- A screenshot, if it helps

## Send footage from your dashcam

The app has only been tested with the Miofive S1. Other cameras name their files differently, print the time in different places and have different lenses, so real clips are the best way to support them. Footage from a camera that already seems to work is useful too.

### Before you send anything

**Issues are public, and so is any link or file you put in one.** Dashcam footage can show your home, your license plate, other people and your conversations. Many cameras also save your GPS location inside the file, even when it isn’t shown on the picture.

- Pick a short drive away from home, work and other places you go often.
- Listen to it first, because the sound is included.
- Don’t blur, trim, convert or rename the clips. That removes the details the app needs. If a clip shows something private, choose another one.
- Only send footage you recorded and are happy for anyone to see.

If you’d rather not share footage, **a list of file names and the camera details below are still very helpful**.

### What to send

- **One or two moments from every camera**, such as the matching front and rear clips. Two clips in a row are ideal, because they show how the camera splits a drive.
- **The original files**, copied straight from the memory card. Clips shared from the dashcam’s phone app are often converted.
- **The folder layout.** To copy a list of everything on the card, open Terminal, type `find ` with a space after it, drag the card into the window and press Return. Check the list for anything private before you post it.

Clips are usually too big to attach to an issue. Upload them to a service such as iCloud Drive, Google Drive or Dropbox and put the link in the issue. You can delete the upload once someone replies that they have it.

### Camera details

Copy this into your issue and fill in what you know:

```text
Make:
Exact model (from the label on the camera or the box):
Rear, cabin or other cameras (model, if separate):
Firmware version:
Resolution and frame rate of each camera:
Lens angle, if the manual gives one:
Loop recording length (1, 3 or 5 minutes, for example):
Video format setting (H.264 or H.265/HEVC):
GPS: built in, add-on or none
What the camera prints on the picture (time, speed, location, logo):
Is the camera mounted upside down or turned?
Did the app find the clips and match the cameras correctly?
```

Sample footage is used only for developing and testing the app. It won’t be added to this repository or shown publicly without asking you first.

## Change the code

Small fixes can go straight to a pull request. For anything bigger, please open an issue first so we can agree on the approach.

1. You need Xcode 26 or later. The [README](README.md) explains the layout and how things work.
2. Add support for a new camera’s file names in `ClipNameTests` first, then make the test pass.
3. Run the tests: `swift test --package-path Packages/DashcamCore`
4. If you change a control, update the matching help page in `DashcamStitcher/DashcamStitcher.help/` and run `scripts/index-help.sh`.

Don’t commit footage. By contributing, you agree that your work is shared under the [MIT License](LICENSE).
