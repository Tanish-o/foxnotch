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

### Release

Merging to `main` is all it takes. If the app changed and every check passes, GitHub Actions builds a signed `FOXNOTCH.dmg` and publishes it, and installed copies update themselves within about a day.

- **Version:** counted up automatically (0.0.1, 0.0.2, …). For a bigger step, raise `MARKETING_VERSION` in `Config/FoxNotch.xcconfig`, for example to `0.1.0`.
- **Release notes:** the changelog section with that version's number, or a generated list if there isn't one.

**One-time setup:** run `scripts/setup-release-signing.sh` on a Mac. It makes the signing certificate and saves it as the `RELEASE_CERTIFICATE` secret. Until that exists, nothing is released.

Keep a private backup of the certificate and never replace it. Installed copies only accept updates signed with it, so with a different one everyone has to update by hand once. That includes moving to an Apple Developer ID later.

To make a disk image locally, use `scripts/build-release.sh`. The options are described at the top of the script.

### Regenerate brand assets

`branding/foxnotch-logo-original.webp` is the source artwork. This command regenerates the app icon and logos from it, and needs Pillow, NumPy and SciPy:

```bash
python3 scripts/make_brand_assets.py
```
