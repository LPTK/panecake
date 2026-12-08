# Panecake

Panecake brings Windows-style alt-tab window switching to macOS, with live window thumbnails and multiple shortcuts.
It is free software, under the [GPL-3.0](LICENCE.md).

Panecake is a fork of [AltTab](https://github.com/lwouis/alt-tab-macos) by lwouis and its contributors, based on
AltTab 10.12.0. It is not affiliated with or endorsed by the AltTab project. All the features of AltTab 10.12.0 are
kept, including the additional shortcuts, the window-capture code was reworked so the app stays light on macOS 26, and
bug fixes from later AltTab versions were backported.

## Changes from AltTab 10.12.0

Modified by LPTK, December 2026 (GPL-3.0 section 5a notice). Main changes:

- **Window capture no longer bloats WindowServer.** On macOS 26, thumbnails are taken with
  `SCScreenshotManager.captureScreenshot`, which doesn't create a capture stream per screenshot. AltTab 10.12.0's
  per-screenshot streams made WindowServer grow by gigabytes and could freeze the Mac for minutes after waking it
  (see upstream issues [#4255](https://github.com/lwouis/alt-tab-macos/issues/4255),
  [#4194](https://github.com/lwouis/alt-tab-macos/issues/4194),
  [#5786](https://github.com/lwouis/alt-tab-macos/issues/5786) and
  [#5861](https://github.com/lwouis/alt-tab-macos/issues/5861)). Fullscreen windows still use the older method,
  because the new one can't capture them while they are on another Space.
- **Fewer captures.** At most 2 captures run at a time, queued captures for the same window are merged, nothing is
  captured in the background while the screen is locked or asleep, and Space or display changes only refresh windows
  on visible Spaces.
- **Bug fixes backported from AltTab 11.** Panecake includes 37 fixes that AltTab made before its June 2026 rework,
  adapted to the 10.12.0 code where needed: crash fixes, more reliable window focusing (across Spaces, when
  un-minimizing, and in Slack and other Electron apps), no interference with unlocking the Mac with an Apple Watch,
  shortcuts and gestures that keep working after sleep and unlock, and fixes to shortcut conflicts, search, drag and drop
  onto thumbnails and the menubar icon. These commits keep their original author and name the upstream commit they come
  from (`git log --grep "cherry picked from"`). Fixes for features that only exist in AltTab 11 aren't included. The
  capture rework above also includes AltTab 11.1.0's fix for a data race crash (upstream commit `f4a54c8`): window state
  is read on the main thread before capturing, instead of from capture worker threads.
- **New name, icons and app ID** (`io.github.lptk.panecake`). On first launch, Panecake imports your AltTab settings
  and usage statistics.
- **No network services.** The Sparkle updater, the App Center crash reporter and the feedback form's upstream bot
  token are removed. The feedback form opens a pre-filled GitHub issue in your browser instead, and "Check for
  updates" opens the [releases page](https://github.com/LPTK/panecake/releases).
- **No bundled Apple assets.** The SF Pro font and the icons copied from System Settings are replaced by SF Symbols
  drawn by the system, so Panecake needs macOS 11 or later.
- **Built from source without Xcode.** [`scripts/build.sh`](scripts/build.sh) compiles the app and its libraries
  with only the Command Line Tools, into a universal (Apple silicon and Intel) app.

## Install

1. Download `Panecake-<version>.zip` from the [releases page](https://github.com/LPTK/panecake/releases), unzip it and
   move `Panecake.app` to `/Applications`.
2. If you used AltTab, quit it and turn off its "Start at login" setting (or delete it), so both don't run at once.
3. Open Panecake, and grant it the Accessibility and Screen Recording permissions it asks for.

Releases that aren't notarized by Apple are blocked on first launch: open System Settings > Privacy & Security, and
click "Open Anyway" next to the message about Panecake.

## Build from source

You need macOS with the Xcode Command Line Tools (`xcode-select --install`); Xcode and CocoaPods are not needed.

```bash
scripts/build.sh
```

This writes `build/Panecake.app`, signed ad hoc. Options, as environment variables:

- `ARCHS="arm64"` builds for one architecture only (default: `arm64 x86_64`).
- `SIGN_IDENTITY="Developer ID Application: …"` signs with your certificate, with the hardened runtime.
- `ZIP=1` also writes `build/Panecake-<version>.zip`.

To notarize a Developer ID build, after storing credentials with `xcrun notarytool store-credentials`:

```bash
xcrun notarytool submit build/Panecake-1.1.0.zip --keychain-profile <profile> --wait
xcrun stapler staple build/Panecake.app
```

Then zip the stapled app again for the release. An ad hoc signature changes with every build, so macOS asks for the
Accessibility and Screen Recording permissions again after you install a new build.

The icons are drawn by [`scripts/generate_icons.swift`](scripts/generate_icons.swift)
(`swift scripts/generate_icons.swift resources/icons`).

The Xcode project, the CocoaPods files and the other scripts come from AltTab and are not maintained for Panecake.

## Credits and licences

- Panecake: GPL-3.0, see [LICENCE.md](LICENCE.md). Based on AltTab by lwouis and its
  [contributors](docs/contributors.md), including the translations.
- [ShortcutRecorder](https://github.com/Kentzo/ShortcutRecorder) by Ilya Kulakov, CC BY 4.0
  ([licence](Pods/ShortcutRecorder/LICENSE.txt)). Modified by LPTK, December 2026: style data is read from loose
  files when no compiled asset catalog is present (`SRRecorderControlStyle.m`).
- [LetsMove](https://github.com/potionfactory/LetsMove) by Andy Kim: public domain.
- [SwiftyBeaver](https://github.com/SwiftyBeaver/SwiftyBeaver) by Sebastian Kreutzberger: MIT.

See also [docs/acknowledgments.md](docs/acknowledgments.md).
