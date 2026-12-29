# Contributing to FOXNOTCH

Bug reports, ideas and pull requests are welcome. For a larger change, please [open an issue](https://github.com/Tanish-o/foxnotch/issues/new/choose) first so the approach can be agreed before you write the code.

## Set up

You need macOS 15 or later and Xcode 16 or later. There are no packages to install.

1. Open `FoxNotch.xcodeproj`.
2. Choose the **FoxNotch** scheme and **My Mac**.
3. Press **⌘R**.

### Keep permissions between builds

Builds are ad-hoc signed by default, so macOS may forget permissions such as Calendar and Automation each time you rebuild. To keep them:

1. In Xcode › Settings › Accounts, add your Apple ID. A free one works.
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`.
3. Set `DEVELOPMENT_TEAM` to your team ID.

`Local.xcconfig` is ignored by Git.

## Find your way around

| Path | Contents |
|---|---|
| `FoxNotch/` | App source |
| `Config/` | Build settings, `Info.plist` and entitlements |
| `docs/` | Architecture, technical notes and screenshots |
| `branding/` | Logo and app icon |
| `scripts/` | Release build and brand asset generation |

Read [Architecture](docs/ARCHITECTURE.md) before adding a feature. Files added under `FoxNotch/` join the target automatically, so don't add them to the project by hand.

## Run the checks

The checks are built into Debug builds. Each command prints its results and exits with a non-zero status if something fails.

```bash
xcodebuild -project FoxNotch.xcodeproj -scheme FoxNotch -configuration Debug -derivedDataPath build/DerivedData build
APP=build/DerivedData/Build/Products/Debug/FoxNotch.app/Contents/MacOS/FoxNotch
"$APP" --test-ai-usage
```

| Option | Checks |
|---|---|
| `--test-ai-usage` | AI usage and task readers |
| `--test-fox` | FOX Companion and settings |
| `--test-home` | Home screen |
| `--test-island` | Default view and notifications |
| `--test-swipe` | Moving between views |
| `--test-updates` | Updater, including an install in a scratch folder |

`--render-states <folder>` writes a PNG of every island state, which is useful for reviewing interface changes and updating screenshots.

## Open a pull request

- Keep each pull request to one change.
- Features must not depend on other features. See the [dependency rules](docs/ARCHITECTURE.md#dependency-rules).
- Use public APIs where they exist, and record any macOS limits you find in the [technical notes](docs/TECHNICAL_NOTES.md).
- Never log personal content such as event titles or track names.
- Add user-visible changes to the **Unreleased** section of the [changelog](CHANGELOG.md).
- Include before and after screenshots for interface changes.

## Maintainer tasks

### Build a release

`scripts/build-release.sh` builds a universal app, signs it with a Developer ID certificate, and creates and notarises `build/dist/FOXNOTCH-<version>.dmg`. It never publishes anything. The one-time setup is described at the top of the script.

To make a DMG for local checks only:

```bash
scripts/build-release.sh --skip-notarize
```

### Publish a release

Installed copies update themselves from the latest GitHub release, so each release needs:

1. A higher `MARKETING_VERSION` in `Config/FoxNotch.xcconfig`, and a dated section in the changelog.
2. A tag with the same number, such as `v1.1.0`. The updater refuses a disk image whose version differs from its tag.
3. The notarised disk image attached to the release. Add it while the release is still a draft: copies that check before it is there are sent to the release page instead.

Sign every release with the same Developer ID team. The updater only installs an app signed by the same developer as the installed one, so after a change of team everyone has to update by hand once.

### Regenerate brand assets

`branding/foxnotch-logo-original.webp` is the source artwork. This command regenerates the app icon and logos from it, and needs Pillow, NumPy and SciPy:

```bash
python3 scripts/make_brand_assets.py
```
