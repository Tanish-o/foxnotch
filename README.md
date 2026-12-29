<div align="center">

<img src="branding/foxnotch-app-icon.png" width="128" alt="FOXNOTCH app icon">

# FOXNOTCH

**Your Mac. Your Island.**

A Dynamic Island for the MacBook notch, with a little fox that lives beside it.

[![Build](https://github.com/Tanish-o/foxnotch/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/Tanish-o/foxnotch/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/Tanish-o/foxnotch?color=8b5cf6)](https://github.com/Tanish-o/foxnotch/releases/latest)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black?logo=apple)
[![MIT License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[Features](#features) · [Install](#install) · [Privacy](#privacy) · [Documentation](#documentation) · [Contributing](CONTRIBUTING.md)

<p>
<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/home-screen-light.png">
  <img src="docs/screenshots/home-screen.png" width="720" alt="The FOXNOTCH home screen: clock, date, battery, next event, CPU, memory and the fox">
</picture>
</p>

</div>

FOXNOTCH turns the notch into a useful space. It shows what's playing, your next event and what your Mac is doing, then shrinks back into the notch when there's nothing to show. It is a native Swift app with no third-party dependencies, no account and no analytics.

## Features

| Feature | What it does |
|---|---|
| **Home screen** | Clock, calendar, battery, system readings and more, in a layout you design: place, resize and theme widgets freely. |
| **Music** | Artwork and playback around the notch for Apple Music and Spotify. Hover for the full player. |
| **Calendar** | Your next events from Apple Calendar, with a live countdown. |
| **Focus timer** | Pomodoro sessions, breaks and countdowns, with optional distraction control and a full-screen break. |
| **System events** | Volume, brightness, power, battery, Wi-Fi and Bluetooth changes, shown in the island. |
| **System Stats** | CPU, GPU, memory, thermals, power, network and storage, measured only while open. |
| **AI agents** | Usage and task progress for coding agents such as Claude Code, Codex and Gemini CLI, as far as each one reports them. |
| **Live activities** | Downloads in progress, and football and cricket scores with your own API key. |
| **FOX Companion** | A fox that roams, naps, dances to your music and reacts to your Mac. Each kind of reaction can be switched off. |

It also has Light, Dark and System appearance, global keyboard shortcuts, launch at login, and a floating island for Macs without a notch.

### Screenshots

<div align="center">

<p><img src="docs/screenshots/music-compact.png" width="420" alt="Music playing around the collapsed notch, with the fox beside it"></p>

<p>
<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/music-expanded-light.png">
  <img src="docs/screenshots/music-expanded.png" width="720" alt="The expanded music player">
</picture>
</p>

<p><img src="docs/screenshots/calendar.png" width="720" alt="The calendar view with a countdown to the next event"></p>

<p><sub>Rendered from the app with sample content.</sub></p>

</div>

## Install

**Requirements:** macOS 15 Sequoia or later, on Apple silicon or Intel. FOXNOTCH is developed on a 14-inch MacBook Pro (M4); other Macs are not yet tested.

1. **[Download FOXNOTCH](https://github.com/Tanish-o/foxnotch/releases/latest/download/FOXNOTCH.dmg)**, open the disk image and drag FOXNOTCH to **Applications**.
2. Open it from Applications. macOS says it can't verify the app, because FOXNOTCH isn't notarised by Apple. Click **Done**.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.

FOXNOTCH then keeps itself up to date. Each update must carry the same signature as the copy you installed, or it is refused.

FOXNOTCH has no Dock or menu bar icon. Look for the island around the notch, and **right-click the fox or the island** for the menu.

<details>
<summary><b>Build from source</b></summary>

With Xcode 16 or later:

```bash
git clone https://github.com/Tanish-o/foxnotch.git
cd foxnotch
xcodebuild -project FoxNotch.xcodeproj -scheme FoxNotch -configuration Release -derivedDataPath build/DerivedData build
cp -R build/DerivedData/Build/Products/Release/FoxNotch.app /Applications/
open /Applications/FoxNotch.app
```

Copies you build yourself don't update themselves.

</details>

<details>
<summary><b>Uninstall</b></summary>

1. Right-click the fox and choose **Quit FOXNOTCH**.
2. Move the app from Applications to the Bin.
3. To remove its settings too, delete `~/Library/Preferences/com.foxnotch.app.plist` and `~/Library/Application Support/FoxNotch`.

</details>

## Music support

| App | Track info | Artwork | Controls | Shuffle | Repeat |
|---|:---:|:---:|:---:|:---:|---|
| Apple Music | ✅ | ✅ | ✅ | ✅ | Off, all, one |
| Spotify | ✅ | ✅ | ✅ | ✅ | On, off |
| Browsers (YouTube, YouTube Music) | – | – | – | – | – |

macOS has no public API for reading other apps' "Now Playing" information, so each player needs its own integration. The [technical notes](docs/TECHNICAL_NOTES.md#music) explain why browsers aren't supported.

## Permissions

Every permission is optional. You can review them all in **Settings › Privacy & Permissions**.

| Permission | Used for |
|---|---|
| Automation (Music, Spotify) | Artwork, progress and playback controls |
| Calendars | Showing your events |
| Accessibility | Showing volume and brightness in the island instead of the macOS indicators |
| Bluetooth | Showing devices as they connect and disconnect |
| Location | Showing the Wi-Fi network name, which macOS only reveals with this permission |
| Downloads folder | Showing downloads in progress |
| Notifications | Optional alerts when a focus session or an AI task ends |

## Privacy

FOXNOTCH has no account, no analytics and no server of its own. Calendar events stay on your Mac, and crash reports are never uploaded.

It connects to the network only for:

- **Album artwork**, from Spotify's image server.
- **Updates**, from GitHub Releases. Automatic updates are on by default; you can turn them off in Settings › About.
- **Sports scores and API usage**, only for services where you add your own API key. Keys are stored in the macOS Keychain.

For AI agent limits, FOXNOTCH asks the tools installed on your Mac, such as Claude Code and Codex. They may contact their own services using your existing sign-in.

## Documentation

- [Architecture](docs/ARCHITECTURE.md): how the code is organised, and how to add a feature
- [Technical notes](docs/TECHNICAL_NOTES.md): what macOS allows, and why the code works the way it does
- [Contributing](CONTRIBUTING.md): development setup, checks and releases
- [Changelog](CHANGELOG.md)

Found a bug or have an idea? [Open an issue](https://github.com/Tanish-o/foxnotch/issues/new/choose). For security problems, see the [security policy](SECURITY.md).

## License

FOXNOTCH is available under the [MIT License](LICENSE).
