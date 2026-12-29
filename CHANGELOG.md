# Changelog

All notable changes to FOXNOTCH. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions: [Semantic Versioning](https://semver.org/).

## Unreleased

### Added
- **Focus timer:** Pomodoro sessions, breaks and countdowns, with focus profiles, optional distraction control and a full-screen break.
- **AI agents:** token usage history, live Claude Code limits, task progress read from local logs, and OpenCode support.
- A guided welcome on first launch, including the optional permissions.
- Notification settings for each kind of island banner, with muting for individual Bluetooth devices.
- Personalisation settings, including the view the island opens on.
- Moving between views with trackpad swipes and the arrow keys.
- Reordering of the tiles in the Apps launcher.

### Changed
- **Automatic updates:** new versions are downloaded from GitHub, checked against FOXNOTCH's own code signature and installed on restart or quit. On by default. Copies built from source are still sent to the release page.
- Animations pause while the displays sleep or the session is inactive, and FOXNOTCH responds to Low Power Mode.
- Theme colours adapt to Increase Contrast.

## 1.0.0 (2026-12-14)

First public release.

### Island
- A Dynamic Island around the MacBook notch: black and seamless with the notch when idle, with a soft purple glow, expanding on hover or click.
- Live activities beside the notch, chosen by priority, with an activity selector when several are running.
- Apps launcher for every feature, global keyboard shortcuts, and a floating island on Macs without a notch.
- Light, Dark (default) or System appearance for the whole island and every window; System follows macOS live. The collapsed island always stays black so it blends with the notch.

### Features
- **Home screen:** a customisable idle screen with widgets (clock, date, calendar, battery, CPU, memory, network, storage, Wi-Fi, the fox and more), placed freely with drag, resize, snapping, layers and undo; layouts, presets and themes in a Home Screen editor.
- **Music:** Apple Music and Spotify with artwork, progress, playback controls, shuffle and repeat.
- **Calendar:** upcoming events from Apple Calendar with a live countdown; data stays on your Mac.
- **System events:** volume, brightness, charger, battery, Wi-Fi and Bluetooth changes shown in the island instead of the macOS indicators.
- **System Stats:** CPU, GPU, memory, thermals, power, network and storage, sampled only while open.
- **AI agents:** discovers Claude Code, Codex and Gemini CLI, shows the usage limits they report, and task progress through each agent's official hooks (opt-in).
- **Activities:** live football and cricket scores with your own API key; downloads in progress.

### FOX Companion
- An animated fox to the right of the notch that roams, naps, dances to music and reacts to your Mac (battery, charger, devices, volume, brightness, new tracks), with a short greeting at launch. Every reaction group can be switched off, and the fox can be hidden or paused.
- Right-click the fox (or the island) for FOXNOTCH's menu: open features, Settings, switch FOXNOTCH or the fox on and off, check for updates, quit. FOXNOTCH has no menu bar icon and no Dock icon.

### App
- Settings in the style of System Settings, launch at login, update check against GitHub Releases (opens the release page, never downloads by itself), crash detection that never uploads anything.
- No account, no analytics, no tracking.
