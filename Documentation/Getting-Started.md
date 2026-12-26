# Getting started

A first day with the code. Afterwards, [Architecture](Architecture.md) explains how the parts fit together.

## Set up

You need an Apple silicon Mac to follow the VS Code steps, and Xcode 27. (The water detector uses features that are new in the macOS 27 SDK.) There are no third-party dependencies.

**In Xcode**, open `DashcamStitcher.xcodeproj` and press ⌘R.

**In VS Code**, install the two recommended extensions, then press F5. Choose “Dashcam Stitcher (example footage)” to skip the file picker. It needs clips in `example_footage/`, which isn't in git because footage shows real places. Any folder of dashcam clips works.

## Run the tests

```sh
swift test --package-path Packages/DashcamCore
```

In VS Code, they're in the Testing sidebar (the flask icon). Choose “Run Tests with Coverage” to see which lines ran. If the sidebar is empty, run **Developer: Reload Window**.

⌘U in Xcode currently runs only `DashcamCoreTests`, so use one of the ways above to run `DashcamMediaTests` too.

Some tests only run when `example_footage/` exists or an environment variable is set. The README lists most of them.

## Read the code in this order

About an hour, and each file prepares you for the next:

1. `DashcamCore/Footage.swift`: what a clip, moment and drive are
2. `DashcamCore/Project.swift`: the edit and everything users can do to it
3. `DashcamCore/RenderPlan.swift`: how an edit becomes a finished video
4. `ProjectTests.swift`: the same rules as short examples
5. `Model/EditorModel.swift`: how the app uses them. Read `edit`, `apply`, `preview` and `refreshPlayer` first
6. `Views/EditorView.swift` and `Views/SegmentBar.swift`: how the screen calls the model
7. `DashcamMedia/Rendering.swift`: where AVFoundation comes in

Leave `EffectCompositor`, `Alignment` and `Straightening` until you need them. They're the hardest parts.

## Follow one click

Set a breakpoint in `EditorModel.edit(_:_:)`, run the app, and click **Split**. Step through and watch:

1. `Project.split(at:)` replace one segment with two
2. `registerUndo` keep the old project
3. `apply` make a new `RenderPlan`
4. `refreshPlayer` find that the files haven't changed, and only update the layout
5. `scheduleSave` wait, then write the file

Every other edit takes the same path.

## A good first change

Teach the app a new filename:

1. Add a line to the list in `ClipNameTests.swift` with an invented name, its expected time and its camera.
2. Run the tests and watch it fail.
3. Change `ClipName` or `Camera` until it passes and nothing else breaks.

## Before you finish

- Run all the tests.
- If you added something that's saved, check that older edits still open. See [Saved files](Architecture.md#saved-files).
- If you changed a control, update its help page and run `scripts/index-help.sh`.
- Try your change with VoiceOver (⌘F5) and with only the keyboard.

## Unfamiliar frameworks

| Framework | What it does here |
|---|---|
| AVFoundation | Reads, plays and writes video |
| Core Image | Blurs, colours and straightens frames |
| Vision | Measures how the picture moves between frames |
| Speech | Turns sound into text |
| Foundation Models | Asks Apple's on-device model whether there's water |
| Observation (`@Observable`) | Redraws views when a model changes |
| Swift Testing (`@Test`, `#expect`) | Runs the tests |
