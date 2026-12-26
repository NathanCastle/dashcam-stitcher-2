# Dashcam Stitcher

A SwiftUI Mac app that joins dashcam clips into one video. README.md covers the layout and tests, and Documentation/Architecture.md the design. RELEASING.md covers releases, which only happen when the user runs `/release`.

- Two targets share the source. Keep Sparkle code inside `#if SPARKLE`, because App Store apps can't include an updater.
- The app has no network entitlement, on purpose. Don't add one.
- The Release notes section of `docs/index.html` is generated. Describe changes people will notice in `release-notes/next.md`, then run `scripts/site-notes.py`.
- `docs/` is the live website, published from `main`.
