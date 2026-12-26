# Releasing

There are two builds of the same code:

| | Direct download | App Store |
| --- | --- | --- |
| Scheme | `DashcamStitcher` | `DashcamStitcher App Store` |
| Updates | Sparkle, from `docs/appcast.xml` | App Store |
| Certificate | Developer ID Application | Apple Distribution (Xcode manages it) |
| Checked by | Notarization: automated, usually minutes | App Review: people, usually days |
| Script | `scripts/release.sh` | `scripts/make-app-store-pkg.sh` |

## One-time setup

The certificate, the notarization login and the Sparkle key belong to the developer, not the app. Dashcam Stitcher shares all three with Wrinklerase, so a Mac that can release one can release the other. On a new Mac:

1. **Sign in to Xcode.** Xcode > Settings > Accounts > **+** > Apple Account, using the account with the paid membership.
2. **Get the certificate.** Import the backed-up `.p12`. To create one instead, select your team in the same place, then **Manage Certificates** > **+** > **Developer ID Application**. Check it with `security find-identity -v -p codesigning`.
3. **Save a login for notarization.** Create an app-specific password at [account.apple.com](https://account.apple.com) under Sign-In and Security. This prompts for it and keeps it in your keychain:

   ```sh
   xcrun notarytool store-credentials wrinklerase --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
   ```

   The scripts look for the name `wrinklerase`. Set `NOTARY_PROFILE` to use another.
4. **Import the Sparkle key**, which signs updates, with `generate_keys -f <backup file>`. The tool is in `.build/packages/artifacts/sparkle/Sparkle/bin/` after a build. Don't make a new key: installed copies only trust the one in `Config/Direct-Info.plist`.

Keep both private keys backed up in a password manager: the certificate as a `.p12` from Keychain Access, and the Sparkle key from `generate_keys -x <file>`. Losing both would leave installed copies of both apps unable to update.

## Every release

In Claude Code, type `/release`. It drafts the version and notes, runs the steps below, and waits for your approval before publishing.

To do it by hand:

### Direct download

1. While you work, describe changes in `release-notes/next.md`, then run `scripts/site-notes.py` to copy them to the website.
2. Get everything onto `main`, but don't push it. The website is published from there.
3. Run `scripts/release.sh prepare 2027.1.15`, with the release date. It sets the version, raises the build number, which Sparkle and the App Store compare, and renames `next.md`. Commit the result.
4. Run `scripts/release.sh build`. It checks that everything is ready, runs the tests, then signs, notarizes and staples the disk image, and writes `docs/appcast.xml`. Nothing is published.
5. Install the disk image from `dist/` and try it.
6. Run `scripts/release.sh publish`. It pushes the source, creates the GitHub release, checks that the public download is the one you tried, then pushes the feed. The feed goes last because it is what offers the update to people. If it stops partway, run it again.

Never replace the disk image on a published release: the feed holds its signature. Ship a fix as a new version.

`scripts/release.sh check` reports what would block a release. To try the disk image without a certificate, run `scripts/make-dmg.sh --local`.

### Testing an update

Do this before publishing if Sparkle, signing, entitlements, or the bundle ID changed. A broken updater can't be fixed by an update. It needs a previous version that has Sparkle, so not 2026.12.25 or earlier.

1. Install the previous version from [Releases](https://github.com/NathanCastle/dashcam-stitcher-2/releases), open it once, and quit.
2. After `scripts/release.sh build`, make a feed that points to this Mac, and serve it. Changing the URL doesn't affect the signature, which covers only the disk image:

   ```sh
   sed 's|https://github.com/[^"]*/Dashcam-Stitcher|http://localhost:8788/Dashcam-Stitcher|' docs/appcast.xml > .build/release/updates/appcast.xml
   python3 -m http.server 8788 --bind 127.0.0.1 --directory .build/release/updates
   ```

3. In another terminal, point the installed app at it, then open the app and choose **Dashcam Stitcher > Check for Updates…**:

   ```sh
   defaults write com.nathancastle.DashcamStitcher SUFeedURL http://localhost:8788/appcast.xml
   ```

4. Afterwards, go back to the real feed with `defaults delete com.nathancastle.DashcamStitcher SUFeedURL`.

### App Store

First time only, in [App Store Connect](https://appstoreconnect.apple.com):

1. Register `com.nathancastle.DashcamStitcher` under [Identifiers](https://developer.apple.com/account/resources/identifiers) if Xcode hasn't already.
2. Apps > **+** > New App: macOS, that bundle ID, and any SKU. This is where you find out whether the name is free.
3. Fill in the listing:
   - **Privacy policy URL:** `https://nathancastle.github.io/dashcam-stitcher-2/privacy.html`. It has to be live before you submit.
   - **App Privacy:** Data Not Collected.
   - **Category:** Photo & Video, to match `INFOPLIST_KEY_LSApplicationCategoryType`.
   - **Screenshots:** at least one, at 1280×800, 1440×900, 2560×1600, or 2880×1800. Don't show real plates, faces or locations.
   - A support URL (GitHub issues works), description, age rating, and price.

Then, for each version:

1. Run `scripts/make-app-store-pkg.sh` and upload the result with [Transporter](https://apps.apple.com/app/transporter/id1450874784).
2. When it finishes processing, install it through TestFlight and test it.
3. Select the build, fill in the review notes, and submit.

Reviewers don't have a dashcam, so give them a link to a few sample clips that you're happy for strangers to see. Suggested review notes:

> Dashcam Stitcher joins the short clips a dashcam records into one video. To try it, download the sample clips from [link], open the app, choose the folder, select a drive and add it. Click a segment in the timeline to change its camera or sound, then click Export.
>
> Everything happens on the Mac. The app has no network entitlement and collects no data. Transcripts use Apple's on-device speech recognition. Marking water crossings needs macOS 27 with Apple Intelligence, and is left out without it.

Likely objections:

- **Trademarks.** Name camera brands only to say what the app works with, and not in the app's name or keywords.
- **Other platforms.** This target also builds for iPhone and iPad, but hasn't been tested there. Submit only the Mac version.

## Troubleshooting

- **"0 valid identities found", but the certificate is in Keychain Access.** Apple's intermediate certificate is probably missing. Download [Developer ID - G2](https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer) and open it to add it to your login keychain. Don't change its trust settings.
- **A stream of keychain prompts during the build.** Every framework and helper is signed separately, and each asks to use your key. Check that the prompt names `codesign`, or `generate_appcast` or `sign_update` for the Sparkle key, then enter your login password and click **Always Allow**. The tradeoff is that anything running as you can then use that tool to sign with the key.
- **The build stops at the disk image's window.** macOS needs permission for the terminal to control Finder: System Settings > Privacy & Security > Automation.
- **People upgrading from 2026.12.25 or earlier are asked about data from a previous version, or have to choose their card again.** Expected: those weren't signed with a certificate. Later versions share a signature, so it shouldn't happen again.
