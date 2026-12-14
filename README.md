<p align="center"><img src="branding/foxnotch-app-icon.png" width="160" alt="FOXNOTCH logo"></p>

# FOXNOTCH

**Your Mac. Your Island.**

FOXNOTCH turns your MacBook's notch into a Dynamic Island: a black, purple-glowing space that shows what's playing, your next event and your own home screen, with a little fox that lives beside the notch.

Version 1.0.0 · macOS 15 Sequoia or later · Free and open source (MIT)

<p align="center">
  <img src="DOCUMENTATION/screenshots/music-compact.png" width="420" alt="Music playing around the notch">
</p>
<p align="center">
  <img src="DOCUMENTATION/screenshots/home-screen.png" width="640" alt="Home screen with widgets and the fox">
</p>
<p align="center">
  <img src="DOCUMENTATION/screenshots/music-expanded.png" width="640" alt="Expanded music player">
  <img src="DOCUMENTATION/screenshots/calendar.png" width="640" alt="Calendar view">
</p>
<p align="center">
  <img src="DOCUMENTATION/screenshots/home-screen-light.png" width="640" alt="Home screen in Light mode">
  <img src="DOCUMENTATION/screenshots/music-expanded-light.png" width="640" alt="Music player in Light mode">
</p>

<sub>Rendered from the app with sample music and calendar content.</sub>

## Features

- **Home screen.** When nothing else is going on, the island shows your own home screen: clock, date, calendar, battery, CPU, memory, network, the fox and more. Add widgets from a gallery, place them anywhere, resize them, pick a look.
- **Music.** Apple Music and Spotify: artwork and a playback indicator around the notch; hover for the full player with progress, controls, shuffle and repeat.
- **Calendar.** Your next events from Apple Calendar with a live countdown. Calendar data stays on your Mac.
- **System events.** Volume, brightness, charger, battery, Wi-Fi and Bluetooth changes appear in the island instead of the macOS indicators.
- **FOX Companion.** A little fox to the right of the notch that roams, naps, dances to your music and reacts to your Mac: worried at low battery, happy when charging, greets your AirPods by name, looks up when the screen brightens. Each kind of reaction can be switched off.
- **AI agents.** Claude Code, Codex and Gemini CLI: what's installed, the usage limits they report, and when a task finishes (opt-in hooks).
- **System Stats.** CPU, GPU, memory, thermals, power, network and storage, measured only while open.
- **Activities.** Live football and cricket scores (with your own API key) and downloads in progress.
- **Light, Dark or System** for the whole island and Settings. The collapsed island stays black so it blends with the notch.
- **Settings like System Settings,** global shortcuts, hover or click to open, launch at login, and a floating island on Macs without a notch.
- **No menu bar icon:** right-click the fox (or the island) for FOXNOTCH's menu.

## Requirements

- macOS 15 Sequoia or later, Apple silicon or Intel.
- Built and tested on a MacBook Pro M4 14". Other Macs are not yet tested.

## Install

A signed and notarised download (DMG) will be attached to the [releases](https://github.com/Tanish-o/foxnotch/releases) once it is available. Until then, build FOXNOTCH from source (below, a few minutes with Xcode) and copy `FoxNotch.app` to **Applications**.

1. Open FOXNOTCH from Applications.
2. FOXNOTCH has no Dock icon and no menu bar icon: look for the island around the notch and the fox beside it. Right-click the fox (or the island) for FOXNOTCH's menu.
3. Settings opens on first launch and lists the permissions FOXNOTCH can use; each one is optional.

To uninstall, quit FOXNOTCH (right-click the fox › Quit FOXNOTCH, or Settings › General) and move it to the Bin. Its settings are in `~/Library/Preferences/com.foxnotch.app.plist` and `~/Library/Application Support/FoxNotch`.

## What works with what

| App | Track info | Artwork | Controls | Shuffle / repeat |
|---|---|---|---|---|
| Apple Music | ✅ | ✅ | ✅ | ✅ (repeat off / all / one) |
| Spotify | ✅ | ✅ | ✅ | ✅ (repeat on / off) |
| Browsers (YouTube, YouTube Music) | ❌ | ❌ | ❌ | ❌ |

macOS has no public API for other apps' "Now Playing" information, so each player needs its own integration. See [Technical notes](DOCUMENTATION/TECHNICAL_NOTES.md).

## Permissions

| Permission | Why | When it's asked |
|---|---|---|
| Automation (Music, Spotify) | Artwork, progress and controls | The first time music plays |
| Calendars | Show your events | When you allow it in the Calendar view or Settings |
| Accessibility | Show volume and brightness in the island instead of the macOS indicators | When those options are on (Settings › System Events) |
| Bluetooth | Show devices connecting | When Bluetooth events are on |
| Location (optional) | Only so macOS reveals the Wi-Fi network name | When you allow it in Settings |

All of these can be checked in **Settings › Privacy & Permissions**.

## Privacy

FOXNOTCH has no account, no analytics and no server, and never uploads crash reports by itself. Calendar events stay on your Mac, in memory. Network requests: album artwork from Spotify's image server, the update check against GitHub (can be turned off), and sports scores only if you turn that on with your own key. The fox's greeting uses your first name as macOS knows it, on your Mac only.

## Build from source

1. Install Xcode 16 or later.
2. Open `FoxNotch.xcodeproj`.
3. Choose the **FoxNotch** scheme and **My Mac**, then press **⌘R**.

From the command line:

```bash
xcodebuild -project FoxNotch.xcodeproj -scheme FoxNotch -configuration Release -derivedDataPath build/DerivedData build
```

The app is then at `build/DerivedData/Build/Products/Release/FoxNotch.app`.

### Signing (recommended for development)

Builds are ad-hoc signed by default. macOS may then forget granted permissions (Calendar, Automation) every time you rebuild. To keep permissions:

1. Xcode › Settings › Accounts: add your Apple ID (free).
2. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`.
3. Set `DEVELOPMENT_TEAM` to your team ID. `Local.xcconfig` is gitignored.

### Release build (maintainers)

`scripts/build-release.sh` builds a universal Release, signs it with a Developer ID certificate (hardened runtime, secure timestamp), makes `build/dist/FOXNOTCH-<version>.dmg`, notarises and staples it. Credentials stay in your keychain (`xcrun notarytool store-credentials FOXNOTCH_NOTARY …`); the script never uploads to GitHub. `--skip-notarize` makes a local test DMG with any signing identity.

### Brand assets

The official logo is `branding/foxnotch-logo-original.webp`. `python3 scripts/make_brand_assets.py` (needs Pillow, NumPy, SciPy) regenerates the app icon, the logo glyph used in FOXNOTCH's menu and the transparent logos from it.

## Project docs

- [Architecture](DOCUMENTATION/ARCHITECTURE.md): how the code is organised, and how to add a feature
- [Technical notes](DOCUMENTATION/TECHNICAL_NOTES.md): macOS capabilities and limits
- [Changelog](CHANGELOG.md)

## Feedback

Found a bug or have an idea? Open an [issue](https://github.com/Tanish-o/foxnotch/issues). FOXNOTCH never sends crash reports by itself; if it detects a crash it offers to show you the report so you can attach it.

## License

MIT. See [LICENSE](LICENSE).
