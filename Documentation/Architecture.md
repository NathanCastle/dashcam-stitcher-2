# Architecture

How Dashcam Stitcher works, for someone opening the code for the first time. For setup and a guided first change, see [Getting started](Getting-Started.md). For product behaviour and the reasoning behind camera-specific numbers, see the [README](../README.md).

## The big picture

The app reads clips from a memory card, lines up the cameras, lets the user edit, and writes one video. Three ideas explain most of the code:

1. **Footage is never copied or changed.** The edit only stores where clips are and which parts to use.
2. **The edit is a plain value.** `Project` is a struct. Every change makes a new `Project`, which makes undo and saving simple.
3. **Preview and export use the same recipe.** `RenderPlan` is worked out from the `Project`. Both the player and the exporter follow it, so they show the same thing.

```mermaid
flowchart LR
    Card[Card or folder] -->|FootageScanner| Found[FoundClip]
    Found -->|FootageLibrary.organize| Moments[FoundMoment, grouped by drive and day]
    Moments -->|ClipStore.inspect| Project
    Project -->|RenderPlan init| Plan[RenderPlan]
    Plan -->|Rendering| Player[AVPlayer preview]
    Plan -->|Rendering + VideoExporter| File[MP4 file]
    Project -->|JSON| Save[Current Edit.json]
```

## Three layers

```mermaid
flowchart TD
    Views["Views (SwiftUI)<br/>DashcamStitcher/Views"] --> Models["App models (@Observable)<br/>DashcamStitcher/Model"]
    Models --> Media["DashcamMedia<br/>files, video, sound, analysis"]
    Models --> Core["DashcamCore<br/>editing rules, no video frameworks"]
    Views --> Core
    Media --> Core
```

| Layer | Its job | Put code here when |
|---|---|---|
| **DashcamCore** | Rules and data: names, pairing, editing, the plan | It can be tested with plain values |
| **DashcamMedia** | Everything that opens a media file | It needs AVFoundation, Core Image, Vision, Speech or Apple's on-device language model |
| **App models** | State the screen shows, saving, undo, playback | It connects the user's actions to the layers below |
| **Views** | Drawing and input | It's only about appearance or gestures |

The first two are in the Swift package `Packages/DashcamCore`, so they build and test without the app. Neither may depend on the app.

## Words the code uses

| Word | Meaning |
|---|---|
| **Root** (`FootageRoot`) | A card, folder or file the user gave access to. Holds a *bookmark*, which is macOS's saved permission to open it again |
| **Clip** | One file from one camera |
| **Moment** | What every camera recorded from one starting time. Usually one clip per camera |
| **Drive** | Moments that follow on from each other with no real gap |
| **Segment** | A piece of the timeline: a range of footage plus settings. What users split and merge |
| **Slice** | Part of the finished video where the files and layout stay the same. One segment can become many slices |
| **Stamp** | The time, place and logo the dashcam prints on its picture |
| **Mini view** | The small picture in the corner |

A *found* type, such as `FoundClip`, was only listed, usually from its filename. `Clip` and `Moment` were opened, so their lengths are real.

### Three ways to count frames

Positions are whole numbers of frames at 30 per second. Mixing these up is the easiest mistake to make:

| Position | Counts along | Example |
|---|---|---|
| **Source** | All imported footage, end to end | `Segment.sourceStart` |
| **Timeline** | All segments, including hidden ones | `EditorModel.playhead` |
| **Output** | The finished video, without hidden segments | `Slice.outputStart` |

`RenderPlan.outputFrame(timelineFrame:)` and `timelineFrame(outputFrame:)` convert between the last two. `Project.moment(atSourceFrame:)` finds the footage behind a source position.

`Project.moments` is only ever added to at the end. That keeps every `sourceStart` correct when footage is added.

## What happens when…

### …the user picks a card

1. `FootageBrowser` notices the card or receives a folder, and saves a bookmark.
2. `FootageScanner` lists the files. `ClipName` and `Camera` read the time and camera from each name. Only a few files are opened, so big cards list quickly.
3. `FootageLibrary.organize` pairs clips by time and groups them into drives and days.
4. The user chooses some, and `EditorModel.add` asks `ClipStore.inspect` for their real lengths.
5. `Moment.aligned` uses those lengths to line up cameras that started late.
6. `Project.add` stores the moments and makes one segment per drive.

### …the user makes an edit

```mermaid
sequenceDiagram
    participant V as View
    participant E as EditorModel
    participant P as Project
    participant R as Rendering
    V->>E: split()
    E->>P: change a copy
    E->>E: register undo with the old Project
    E->>E: make a new RenderPlan
    alt same files and times
        E->>R: new layout only (fast)
    else different files or times
        E->>R: rebuild the composition
    end
    E->>E: save after 0.4 seconds
```

- Permanent changes go through the private method `EditorModel.edit(_:_:)`. It handles undo, the new plan and saving.
- While dragging, changes go to `draft`, which the preview shows but undo and saving ignore. `keepDraft` turns it into one normal edit.
- `Rendering.MediaLayout` decides whether the composition can be reused. Splitting or moving the mini view doesn't need a rebuild. Hiding a segment does.

### …a frame is drawn

`Rendering.videoComposition` chooses between two compositors:

- **AVFoundation's own**, when the picture only needs placing. It's the quickest.
- **`EffectCompositor`**, when anything needs blurring, cropping, straightening, enhancing, cleaning or drawing. It uses Core Image. The order matters: remove noise, enhance, blur the stamp, straighten, add the mini view, then draw annotations.

Removing noise (Super Enhance) needs neighbouring frames as well as the current one. The `NoiseReducer` actor keeps them, and `EffectCompositor` gives it frames one at a time, in order. It only works on some Macs, so check `NoiseReducer.isAvailable`.

The preview renders at 1080p and export at the largest camera's size.

### …the user exports

`ExportModel` starts `VideoExporter`, which reads composed frames, fills gaps to keep exactly 30 fps, and writes HEVC video and AAC sound to a temporary file. The file only moves to its destination once it's complete.

Meanwhile `ExportScreen` covers the window, and `EditorCommands` turns off the menus. Read `isActive` or `isRunning` there, not `state`, which changes with every bit of progress. The screen stays until the user closes the result.

### …the app looks through footage by itself

Two models work through clips one at a time while the editor is open:

| Model | Uses | Finds | Saved in |
|---|---|---|---|
| `TranscriptModel` | `Transcriber` | What was said | `Transcript.json` |
| `ActionModel` | `MotionMeter`, then `WaterSpotter` | Rough driving and water | `Action.json` |

Results are stored by clip, not by timeline position. `Project.transcript(from:)` and `Project.action(from:)` place them on the timeline after each edit.

## Who does the work, and where

- **The main actor** runs views and app models. The app target makes this the default, so you won't see `@MainActor` written on them.
- **Actors** protect shared caches: `ClipStore` (opened files), `NoiseReducer` (recent frames), `ThumbnailLoader` (stills) and `ColorMeter` (brightness).
- **`@concurrent` functions** run away from the main actor: scanning, building compositions, exporting and analysis.
- **`nonisolated(unsafe)`** marks AVFoundation objects the compiler can't prove are safe to share. Each use needs a real reason, so avoid adding more.

Views get models with `@Environment(EditorModel.self)`. `DashcamStitcherApp` creates one of each.

## Menus and shortcuts

- `EditorCommands` is the menu bar. `SegmentMenuItems` is shared by its Segment menu and the timeline's right-click menu, so both offer the same things.
- `Shortcut` lists the keys. Menus use it, and so do the hints that `shortcutHint` shows above buttons.
- **Don't read `playhead` in a menu, even through another property.** It changes on every frame, so the menus would be rebuilt 30 times a second and flicker. Read stored values such as `EditorModel.canSplit`, which only change when the answer does.

## Saved files

They're in `Application Support/Dashcam Stitcher`. For the installed app, that's inside its sandbox: `~/Library/Containers/com.nathancastle.DashcamStitcher/Data/Library/`.

| File | Holds | If it's lost |
|---|---|---|
| `Current Edit.json` | The `Project` | The user's edits are gone |
| `Transcript.json` | Speech, by clip | Made again |
| `Action.json` | Movement and water, by clip | Made again |

**When you add a saved property, older files must still open.** Properties usually need a fallback, and there are two patterns:

- An `init(from:)` that uses `decodeIfPresent`, as in `Clip`.
- A `KeyedDecodingContainer` extension, as at the bottom of `Annotation.swift`. Swift's generated decoding picks up this more specific `decode`, so the extension looks unused but isn't. **Don't delete it**, even if a tool says it's dead code.

Add a test like `olderEditsStillOpen` whenever you do this.

## Where to change things

| To… | Start in |
|---|---|
| Support another dashcam's filenames | `ClipNameTests`, then `ClipName` and `Camera` |
| Change how cameras are matched | `Footage.swift` (by name), `Alignment.swift` (by real length) |
| Add an editing command | `Project`, then `EditorModel`, `Shortcut`, `SegmentMenuItems` and `SegmentBar` |
| Add a per-segment setting | `SegmentSettings`, `RenderPlan.Slice`, `Rendering` |
| Add a picture effect | `RenderPlan.Slice`, `Rendering.effectInstructions`, `EffectCompositor` |
| Support another lens or stamp position | `Lens.known`, `StampRemoval.usualRegion` |
| Change the export format | `VideoExporter` |
| Change the timeline | `TimelineView`, `ActionStrip` |
