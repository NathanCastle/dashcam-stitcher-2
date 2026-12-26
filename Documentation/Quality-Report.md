# Quality report, 25 December 2026

A review of version 2026.12.25 (commit 85cb9fd). None of the problems below have been fixed yet.

## Summary

**The foundations are good, better than most hand-written apps this size.** The editing rules are separate from the screen, well named and well tested. There's little duplication, no force-unwrapped `try!` or `as!`, and no warnings from the app's code on macOS or iOS builds.

**The weak part is the layer that connects them to the screen.** It's about half of the non-test code (3,065 of 6,178 lines) and has no tests. That's where all the serious bugs are, and most share one cause: when something goes wrong, the app says nothing.

| Topic | State | In short |
|---|---|---|
| Duplication | Good | 0.9% of lines |
| Usability | Good, with gaps | Clear and polished, but missing some standard Mac behaviour |
| Accessibility | Needs work | Labels are good; several things need a mouse |
| Tests | Split | 97% and 79% of lines in the two package parts, 0% in the app |
| Structure | Good | One file does too much |
| Architecture | Good | Now [documented](Architecture.md) |
| Reliability | **Needs work** | Edits can be lost or stop working without explanation |
| Large projects | Good to about 8 hours | Dragging gets slow beyond that |

## Fix these first

I reproduced 1–3, 5, 6 and the unsaved edit in 4 by running the app's real model code in a separate test harness. The rest come from reading the code.

### 1. An unreadable save file is replaced without a word

If `Current Edit.json` is damaged, or was written by a newer version, the app opens as if there were no edit. Adding footage then overwrites the file, and the edit is gone for good.

*Where:* [EditorModel.restore](../DashcamStitcher/Model/EditorModel.swift#L89). *Fix:* rename the unreadable file to keep it, tell the user, and store a version number in the file.

### 2. One missing clip disables the whole edit

I deleted one of three clips and reopened the edit. The preview was empty and Export was off, with no message. Dashcams overwrite old clips routinely, so users will probably hit this.

*Where:* [Rendering.make](../Packages/DashcamCore/Sources/DashcamMedia/Rendering.swift#L52) fails if any clip fails, then [refreshPlayer](../DashcamStitcher/Model/EditorModel.swift#L456) only checks whether the whole card is missing. *Fix:* leave a gap for the missing clip, mark it on the timeline, and say how many are missing.

### 3. Adding a second camera later does nothing

I added a folder of front clips, then a folder of rear clips from the same times. The rear clips were ignored, with no message. This affects anyone whose cameras save to separate folders or cards, unless they pick a folder holding both.

*Where:* [Project.add](../Packages/DashcamCore/Sources/DashcamCore/Project.swift#L203) skips any moment whose start time it already has. *Fix:* add the new camera to the existing moment. At least say the clips were skipped.

### 4. Quitting loses work

- **During an export:** closing the window quits a single-window app like this one, which ends the export without asking.
- **Just after an edit:** saving waits 0.4 seconds and nothing saves early on quit. An edit wasn't on disk 0.1 seconds after it was made.

*Where:* [scheduleSave](../DashcamStitcher/Model/EditorModel.swift#L149); nothing handles quitting. *Fix:* add an app delegate that saves immediately, and asks before quitting during an export.

### 5. Failed saves are hidden

I blocked the save file and kept editing. The app gave no sign that nothing was being saved, as would happen on a full disk. *Fix:* show a lasting warning.

### 6. Undo forgets where footage moved to

After using **Locate…** to find moved footage, undoing an earlier edit also restores the old location. It works until the app is reopened, then the footage is missing again.

*Where:* [reconnect(_:at:)](../DashcamStitcher/Model/EditorModel.swift#L110). *Fix:* keep file locations out of undo.

### 7. Cancelling “Add Footage” doesn't cancel it

**Cancel** closes the sheet, but the import carries on and the clips still appear. The first import can't be cancelled at all. *Where:* [ImportView footer](../DashcamStitcher/Views/ImportView.swift#L131).

## 1. Duplication

**Result: 75 repeated lines out of 8,291, tests included.** Under 3% is usually considered good. Only these are worth tidying:

| Repeated | Where |
|---|---|
| Making a small still from a video | [ColorMeter](../Packages/DashcamCore/Sources/DashcamMedia/ColorMeter.swift#L63), [ThumbnailLoader](../Packages/DashcamCore/Sources/DashcamMedia/ThumbnailLoader.swift#L31) |
| Loading and saving a JSON file | [ActionModel](../DashcamStitcher/Model/ActionModel.swift#L93), [TranscriptModel](../DashcamStitcher/Model/TranscriptModel.swift#L85) |
| The round resize handle | [PreviewView](../DashcamStitcher/Views/PreviewView.swift#L139), [RegionHandle](../DashcamStitcher/Views/RegionHandle.swift#L37) |
| The still shown while loading | [ImportView](../DashcamStitcher/Views/ImportView.swift#L266), [ThumbnailView](../DashcamStitcher/Views/ThumbnailView.swift#L4) |

Tools miss repeated *ideas*. I found two by reading:

- **Adding up moment lengths to find a position** happens in `moment(atSourceFrame:)`, `action(from:)` and `transcript(from:)`. One stored list of positions would replace them, and fix the main speed problem below.
- **Menu and button versions of a command** are written separately, and have drifted: showing a hidden segment from the menu is called “Hide” in Undo, but “Show” from the button.

### Tools

| Tool | Finds | Try it |
|---|---|---|
| **jscpd** | Copied code | `npx jscpd@4 --min-tokens 50 --format swift DashcamStitcher Packages/DashcamCore/Sources` |
| **PMD CPD** | Copied code; the long-standing alternative. Needs Java | `pmd cpd --language swift --minimum-tokens 50 --dir DashcamStitcher` |
| **Periphery** | Unused code | `brew install periphery`, then `periphery scan` |
| **SwiftLint** | Style, long functions, some accessibility mistakes | `brew install swiftlint` |
| **swift-format** | Formatting. Comes with Xcode | `xcrun swift-format lint -r DashcamStitcher` |

I'd use jscpd now and then, and SwiftLint with a short list of rules. Its defaults gave about 200 warnings, mostly about line length and short names like `x`. I didn't run CPD or swift-format.

Periphery found one property that's really unused (`visibleFrameCount`) and some used only by tests. **It wrongly lists the `decode(_:forKey:)` functions. Deleting those would break old saved edits.**

## 2. Usability and accessibility

I judged this from the code and the screenshots in the repository, not by using the app or running VoiceOver.

**Already good:** named undo steps, tooltips with shortcuts, a real Help Book, helpful empty screens, drag and drop on the import screen, pinch to zoom, and toolbars that adapt to narrow windows.

### Accessibility gaps

| Gap | Who it affects | Fix |
|---|---|---|
| The mini view, blurs and text can only be moved by dragging | Keyboard, Switch Control and VoiceOver users | Arrow keys to nudge, plus accessibility actions |
| Clips in the import list respond only to taps ([MomentRow](../DashcamStitcher/Views/ImportView.swift#L254)) | Keyboard users | Use a real `Toggle`, or list selection |
| The playhead is hidden from VoiceOver | VoiceOver users | Make it an adjustable control that reads the time |
| Text sizes of 8 and 9 points are fixed | Low vision | Use text styles |
| Transcript scrolling ignores Reduce Motion | Motion sensitivity | Check the setting before animating |

Before each release, try the main tasks using only the keyboard, then with VoiceOver, and run Xcode's **Accessibility Inspector** audit.

### What a Mac user would miss

Roughly in order of value for effort:

1. **A complete File menu.** Add Footage (⌘O), Export (⌘E) and Start Over are only in the toolbar. Every command should be in a menu, where people look for it and Help can find it.
2. **Zoom and layout in menus**, such as ⌘+ and ⌘− for zoom and ⌘1 to ⌘4 for layouts.
3. **Export feedback outside the window**: progress on the Dock icon and a notification when it's done.
4. **Right-click menus on timeline segments.** The preview has them, but the timeline doesn't.
5. **Drop footage onto the editor**, not only the import screen, and onto the Dock icon.
6. **J, K and L for playback**, and Home and End. Video editors expect them.
7. **Remember the zoom level** between launches.
8. **Small touches:** a trackpad tap when the mini view snaps to a corner, dragging the finished video straight out of the “ready” popover, and a Shortcuts action to export.

Also, **Enhance** and **Straighten** are in the **Annotate** menu, where few would look. A **Video** menu would suit them. **Start Over** has a trash icon that matches the segment's **Delete**.

## 3. Tests

All tests passed: 89 ran and 3 were skipped, because those only run when asked for. The whole run took 29 seconds, mostly building.

**Quality is high.** Tests export real video and check its pixels, open saved files from older versions, and try 300 randomly generated drives for gaps and repeats. They check behaviour, not inner workings.

| Part | Lines covered |
|---|---|
| DashcamCore | 97% |
| DashcamMedia | 79% |
| App models and views | **0%** (there's no test target) |

Notable gaps in DashcamMedia: `ThumbnailLoader` and `WaterSpotter` (0%), and `MotionMeter` (25%). These figures are from your Mac, where `example_footage/` exists. They'd be lower elsewhere because some tests would be skipped.

**Biggest improvement:** move the app models, such as `EditorModel`, into the package, and pass in the save folder. The existing test command would then cover them, and each bug above could get a test. My harness did this with small changes to two files.

After that, add a few UI tests for the main path: import, split, export.

### VS Code

**Set up now, in [.vscode/settings.json](../.vscode/settings.json).** The Swift extension only looks in subfolders if asked, and by default skips folders called `Packages`, which is where yours is. I confirmed both in the installed extension's code, but couldn't check the sidebar itself. Run **Developer: Reload Window**, then open the Testing sidebar.

You can run or debug one test there, or use **Run Tests with Coverage** to colour the lines.

### Automation

- **⌘U in Xcode runs only half the tests.** The scheme leaves out `DashcamMediaTests`.
- **Nothing runs the tests for you.** A GitHub Actions workflow could build both platforms and test every push. Check first that GitHub offers a Mac with Xcode 27.

## 4. Code structure

**Would a professional find it clear? Yes.** The layers are sensible, names are plain, and comments explain *why*, often with measurements. It uses current Apple patterns: `@Observable`, Swift 6 concurrency checking, structs for data, and Swift Testing. They would probably raise these:

| Point | Suggestion |
|---|---|
| [EditorModel](../DashcamStitcher/Model/EditorModel.swift) does saving, undo, editing, playback and colour measuring in 551 lines | Split out saving and playback |
| Errors are discarded with `try?` in 45 places, and nothing is logged | Handle the ones users need to know about. Log the rest with Apple's `Logger` |
| Some files hold more than their name says: `StraightenControl` is in `EnhanceControl.swift`, and all the menus are in `DashcamStitcherApp.swift` | One main type per file |
| The `KeyedDecodingContainer` extensions are clever but surprising | Keep them, or write `init(from:)` as `Clip` does |
| No SwiftUI previews | Add some for the small controls |
| `Camera`'s display names are also its saved values | Separate them before translating the app |

## 5. Architecture

Written for a junior engineer, with diagrams:

- [Getting started](Getting-Started.md): setup, reading order, and a first change
- [Architecture](Architecture.md): the big picture, vocabulary, what happens when, and where to change things

## 6. Audit

### Very large projects

I measured release code with made-up projects: two cameras and one-minute clips.

| | 1 hour | 8 hours | 24 hours |
|---|---|---|---|
| Work for each step of a drag | 0.5 ms | 22 ms | **190 ms** |
| `Action.json`, rewritten after every clip | 0.1 MB | 1.2 MB | 3.5 MB |

A smooth drag needs each step to take less than about 16 ms. At 8 hours, dragging the mini view or a slider will start to stutter. At 24 hours, it will feel broken.

- **Cause:** [moment(atSourceFrame:)](../Packages/DashcamCore/Sources/DashcamCore/Project.swift#L246) counts from the start every time, so twice the footage takes four times as long. Storing each moment's position should fix it.
- **`Action.json`:** the whole file is rewritten up to twice per clip, on the thread that draws the screen. That's up to about 0.8 GB of writing over an 8-hour project. Save every 30 seconds instead.
- **Timeline stills:** the app keeps up to 3,000, which I calculate at about 390 MB, and never frees them when memory is short. Use a limit in megabytes.

**These held up well:** 2,880 clips opened without running out of open files, even at the usual limit of 256. Export time grew in step with length, and memory stayed under 50 MB for an 8-minute export from 480 clips. Those were tiny test clips on an internal drive, so **real 4K footage on a memory card is still worth testing**.

### Background work

The action strip is on by default. Your README puts it at about 42 seconds per minute of trail, so 8 hours of trail would take over 5 hours. It carries on during playback, export, battery use and Low Power Mode. Consider pausing it for those.

### Sharing the app

- **It isn't signed or notarized**, so people have to override a security warning in System Settings. Many will give up. Fixing it needs an Apple Developer account, which the App Store needs too.
- **There's no way to learn about updates.** Sparkle is the usual tool outside the App Store.
- **You won't hear about crashes** unless someone reports them. Logging and an “Export Diagnostics” command would help.
- **It needs macOS 26**, which leaves out many Macs. That's a fair choice if it's deliberate.
- **The instructions say Xcode 26 will do**, but `WaterSpotter` uses features new in macOS 27, so it probably needs Xcode 27. I only had 27 to test with.

### Privacy and security

This is a strength: the app is sandboxed, asks for read-only access to footage, has no third-party code, and has no network permission. Two things to know:

- **Blurs may not be private enough.** Blurred text can sometimes be recovered. For addresses and plates, suggest **Block** or **Crop** in the help.
- **File access is never released.** [FootageAccess.open](../DashcamStitcher/Model/FootageAccess.swift#L14) runs again whenever a card comes or goes. It also ignores macOS's warning that a saved permission needs refreshing.

### Other limits

- Every export is 30 fps, so 60 fps footage loses half its frames.
- If the disk fills up during an export, the message blames the footage connection.
- Only the Miofive S1 has been tested with real clips.
- The iPhone and iPad version builds, but hasn't been tested. An App Store version would also need a privacy manifest.
- All text is English only.

## Suggested order

1. **Protect people's work:** problems 1, 4 and 5
2. **Stop silent failures:** problems 2, 3, 6 and 7, with logging
3. **Make it stay fixed:** move the app models into the package, test them, and run tests on GitHub
4. **Speed up large projects:** store moment positions, and save `Action.json` less often
5. **Feel at home on the Mac:** File menu, keyboard access, export notifications
6. **Reach more people:** signing and notarization

Steps 1 and 3 fit well together, because the fixes are easier to trust with tests.
