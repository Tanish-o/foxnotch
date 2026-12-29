# Technical notes

What we found out about macOS while building FOXNOTCH: what is possible with public APIs, what isn't, and why the code works the way it does. Read this before you change media, notifications or the window.

## Reference environment

- MacBook Pro, Apple M4, built-in Liquid Retina XDR display with notch (3024 × 1964).
- macOS 27.0.1, Xcode 27.2.
- Deployment target: macOS 15.0 (Sequoia).

## The island window

- An `NSPanel` with `.borderless` + `.nonactivatingPanel`, at window level `mainMenu + 3`, so it draws over the menu bar and never takes focus from the user's app.
- Collection behaviour `.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle`: present on every Space and over full-screen apps, and left out of Mission Control and ⌘` cycling.
- `constrainFrameRect` is overridden. Otherwise AppKit pushes borderless windows below the menu bar.
- The panel is a fixed 820 × 360 pt transparent canvas at the top centre of the screen. The island is drawn inside it with SwiftUI. **The panel ignores mouse events except while the pointer is inside the island's current frame**, so the transparent area never blocks menu bar items or apps.

### Notch detection

- `NSScreen.safeAreaInsets.top > 0` means the screen has a notch.
- `auxiliaryTopLeftArea` and `auxiliaryTopRightArea` are the menu bar areas on either side of the camera housing. Notch width = screen width − left width − right width. Notch height = `safeAreaInsets.top`.
- Screens without a notch get a virtual 190 pt island, as tall as the menu bar. A Settings slider can move it down so it floats (then it is a rounded rectangle on all sides).
- Geometry is recomputed on `NSApplication.didChangeScreenParametersNotification` (resolution change, display plugged in or out, arrangement change).
- The island shows on one display: the notched built-in one by default, or the main display (Settings › General).

### Hover detection

- A **global** `NSEvent` monitor for `mouseMoved` sees the pointer while it is over other apps. No permission is needed for mouse-moved monitoring (only key events need Accessibility).
- While the pointer is over the island, mouse-moved events go to our panel and might not reach the monitors. So a 20 Hz timer runs **only while the island is hovered or open** and checks `NSEvent.mouseLocation` until the pointer leaves. At idle no timer runs.
- Leaving starts a collapse after the user's delay (default 500 ms); coming back cancels it.

### Measured geometry (MacBook Pro M4 14", default scaling)

**Collapsed island size (2026-12-13 correction).** macOS reports the housing only indirectly: the gap between `auxiliaryTopLeftArea` and `auxiliaryTopRightArea` (185 pt on the 14" M4) and `safeAreaInsets.top` (32 pt). The island used exactly those values, so its walls sat on the housing's own edge and its bottom 1 pt above the menu bar's bottom (`frame.maxY - visibleFrame.maxY` = 33 pt); the visible outline was the hardware's, and the island read as a smaller shape under the notch. Now: body width = gap + 2 × `NotchGeometry.sideBleed` (2 pt) = 189 pt, height = menu bar height clamped to safeTop…safeTop+4 = 33 pt, panel x rounded to device pixels. Assumption: the physical housing lies within the reported gap (Apple documents the auxiliary areas as the unobscured parts beside it); the 2 pt bleed covers edge tolerance and anti-aliasing and matches what other open-source notch apps use (gap + 4).

| Value | Reading |
|---|---|
| `NSScreen.frame` | 0, 0, 1512 × 982 pt (3024 × 1964 px, scale 2) |
| `visibleFrame` | 0, 0, 1512 × 949 (menu bar 33 pt) |
| `safeAreaInsets.top` | 32 pt = notch height |
| `auxiliaryTopLeftArea` / `…Right` | 0…663.5 and 848.5…1512 → notch 185 pt wide, centre x 756 |
| Island panel | 820 × 360 at x 346, flush with the top edge |

- Pixel measurement of the live island showed its black area ending exactly at 32 pt (the notch bottom). What read as "slightly below the notch" was the 1 pt rim, which was stroked *centred* on the edge (half of it below the notch), plus the idle glow spreading ~25 pt down. The rim is now drawn inside the shape and the idle glow spread is reduced (`IslandLayout.glowSpread`).
- The island and panel are centred on the measured notch centre (`NotchGeometry.notchMidX`), not on the screen centre.
- The panel covers the notch, so AppKit gives its content view a 32 pt top safe-area inset. `IslandHostingView` reports zero insets and `safeAreaRegions = []`, so SwiftUI draws from the very top.
- Geometry is logged at launch and on every display change (category `island`).

### Purple glow

- Two blurred copies of the island shape (radius 26 and 7) behind the black island. Only the light spilling past the edges is visible. The physical notch is black, so this reads as light around the notch.
- Strength per mode: idle 0.45, live activity 0.7, alert 0.9, expanded 1.0, times the user's intensity. Changes animate with the island.
- The glow is SwiftUI in our own window, so no private APIs are involved. When FOXNOTCH is disabled or quits, the window goes away and so does the glow.

### Rendering notes

- App icons from `NSWorkspace` must be flattened to bitmaps before use in island views (`NSImage.flattened(pointSize:)`); drawn directly they can wash out the whole island in off-screen renders.
- Prefer `islandGlow(_:radius:)` (blurred shape behind the view) over `.shadow` for purple light on island content.
- Debug builds can render every state to PNG: `FoxNotch --render-states <folder>` (see `App/DebugSnapshots.swift`). `ImageRenderer` can't draw `ScrollView` contents, so the notification list renders empty there; that's a renderer limit, not an app bug.

## Music

### What exists

| Approach | Public? | Works on macOS 15.4+? | Used |
|---|---|---|---|
| `MediaRemote.framework` (system "Now Playing") | **Private** | Apple blocked it for third-party apps in 15.4 | No |
| Distributed notifications from players (`com.apple.Music.playerInfo`, `com.spotify.client.PlaybackStateChanged`) | Public API (`DistributedNotificationCenter`); the names are the apps' long-standing broadcasts | Yes | **Yes**, for track info and play state |
| AppleScript / Apple Events to Music and Spotify | Public, documented scripting dictionaries | Yes, needs Automation permission | **Yes**, for position, artwork and controls |
| Browser tabs (YouTube, YouTube Music in Safari/Chrome) | No public API exposes another app's media session | n/a | **No** (see below) |
| `MPNowPlayingInfoCenter` | Public, but only for publishing *your own* app's now-playing info | n/a | No |

### Support matrix

| App | Title / artist | Play state | Artwork | Controls | Position |
|---|---|---|---|---|---|
| Apple Music | ✅ no permission | ✅ | ✅ Automation | ✅ Automation | ✅ Automation |
| Spotify (desktop) | ✅ no permission | ✅ | ✅ Automation + download from Spotify's CDN | ✅ Automation | ✅ |
| YouTube / YouTube Music in Safari or Chrome | ❌ | ❌ | ❌ | ❌ | ❌ |
| Other apps | ❌ | ❌ | ❌ | ❌ | ❌ |

Verified so far (2026-12-12): Spotify state is read over AppleScript after Automation was allowed.

**Browsers:** The only public routes are AppleScript `do JavaScript` (Safari) and `execute javascript` (Chrome). Both need the user to turn on "Allow JavaScript from Apple Events" in the browser's Develop menu, and they inject script into web pages. That's fragile and has real privacy and security weight, so FOXNOTCH doesn't do it.

**Visualizer:** Reading another app's audio levels needs a Core Audio process tap or ScreenCaptureKit audio capture. Both need a recording permission that looks alarming in a menu bar utility. The bars are an animation driven by play state. They stop completely (no timer) when paused.

### Browsers

There is no public, permission-free way to read or control media playing in a browser. `MediaRemote` (the system Now Playing data) is private and blocked for third-party apps since macOS 15.4. The remaining route, AppleScript "execute JavaScript" in Safari or Chrome, needs the user to turn on a developer setting ("Allow JavaScript from Apple Events") and runs script inside their web pages; FOXNOTCH does not do that. Browser playback is therefore simply not shown.

### Performance notes

- Artwork is decoded off the main thread and downsized to 320 px (`ArtworkDecoder`). On a track change the previous cover stays until the new one is ready, then cross-fades.
- The waveform uses one `TimelineView(.animation(minimumInterval:paused:))` that stops when playback pauses; its glow has a fixed size so it isn't re-blurred per frame.
- The progress bar ticks once a second only while playing and glides linearly between ticks.
- Calendar reloads on hover only if its data is over a minute old (EventKit pushes changes anyway).

### Automation permission

- The first AppleScript sent to Music or Spotify makes macOS ask "FOXNOTCH wants to control Music". Scripts run on a background queue because that prompt blocks the calling thread.
- If the user says no, error -1743 comes back. Track info still works (it comes from notifications); the expanded view shows a hint with a link to Privacy & Security › Automation.
- We never send a script to an app that isn't running, because `tell application` would launch it.

## Calendar

- EventKit, `requestFullAccessToEvents()` (macOS 14+). Usage string `NSCalendarsFullAccessUsageDescription`. Hardened runtime entitlement `com.apple.security.personal-information.calendars`.
- Access is requested only when the user presses **Allow Access** in the Calendar view, never at launch.
- Events from all calendars, from the start of today through the end of the Nth following day (default 7). If none, the next events within 60 days are shown instead (`eventsAreBeyondWindow`).
- At start, FOXNOTCH logs per-calendar event **counts** (no titles) to category `calendar`, for diagnosing "no events" reports. Ended and cancelled events are skipped. Reloaded on `EKEventStoreChanged`, on wake and every 5 minutes.
- Nothing is cached to disk.

## Other apps' notifications (not implemented)

FOXNOTCH doesn't read other apps' notifications. What was learned while investigating it:

- **macOS has no public API for a third-party app to receive, intercept or suppress other apps' notifications.** `UNUserNotificationCenter` covers only your own app. The Notification Center database is private and needs Full Disk Access; don't use it.
- The only public route is the Accessibility API on `com.apple.notificationcenterui`, reading banners macOS already shows (needs Accessibility permission; the original banner still appears).
- Verified on macOS 27.0.1: a banner is an `AXGroup` with subrole `AXNotificationCenterBanner` inside a full-screen `AXSystemDialog` window titled "Notification Center"; its description starts with the app name; texts have ids `title`, `subtitle`, `body`. Notification Center also keeps one window per desktop widget, which must never be treated as notifications.

## Keyboard shortcuts

- Carbon `RegisterEventHotKey`. It's old but public, the standard way to register global hotkeys, works from a background app, and needs no Accessibility permission.
- Defaults are ⌃⌥I (toggle the island), ⌃⌥M (Music) and ⌃⌥C (Calendar). ⌃⌥Space was avoided because macOS uses it to switch input sources.
- If registration fails (another app owns the combination), Settings shows "In use by another app".

## Background operation and login

- `LSUIElement = YES`: no Dock icon and no main window. AppKit lifecycle (`main.swift`), with SwiftUI used for views only.
- Launch at login: `SMAppService.mainApp` (macOS 13+). Turned on once at first launch in **Release builds only**, so a DerivedData debug build never becomes a login item.

## Crash recovery

- A marker file in `~/Library/Application Support/FoxNotch/session.running` is created at launch and removed on clean quit. If it's there at launch, the last session crashed: FOXNOTCH says so and offers to reveal the crash report in `~/Library/Logs/DiagnosticReports`. Nothing is uploaded.
- Turned off in Debug builds (stopping from Xcode kills the app without a clean quit).
- **Not done yet: automatic relaunch after a crash.** The planned approach is a LaunchAgent registered with `SMAppService.agent(plistName:)`, with `KeepAlive = { SuccessfulExit = false }`, which would also replace the login item.

## Updates

- `UpdateManager` checks `GET https://api.github.com/repos/<repo>/releases/latest` at most once a day. The repository comes from `FN_GITHUB_REPOSITORY` in `Config/FoxNotch.xcconfig` (`FNGitHubRepository` in `Info.plist`); if it is empty, no request is made.
- `UpdateInstaller` installs in place. The release's `.dmg` is downloaded, mounted out of sight, and the app is copied next to the installed one. That copy must be intact, meet the running app's designated requirement (`SecStaticCodeCheckValidity`, all architectures, nested code) and have the release's version. It is swapped in with `replaceItemAt` as FOXNOTCH quits, or at once with "Restart Now".
- The code signature is the only trust anchor, so there is no appcast and no separate update key.
- Releases are signed with one self-signed certificate (`scripts/make-signing-certificate.sh`), so every release has the same requirement and macOS keeps permissions across updates. They are not notarised, so Gatekeeper asks once on first install.
- An ad-hoc signature's requirement is the hash of that one build, so nothing else can meet it. Those copies, apps macOS runs translocated, and apps in folders that can't be written to open the release page instead.

## Signing and permissions during development

- On the maintainer's Mac, `Config/Local.xcconfig` (gitignored) signs with a self-signed **"FOXNOTCH Development"** code-signing certificate in the login keychain (created 2026-12-13, valid 10 years). The signature stays the same across rebuilds, so Calendar / Automation permission is granted once. Self-signed certificates have no team ID, so `ENABLE_DEBUG_DYLIB = NO` is required (otherwise dyld refuses `FoxNotch.debug.dylib`). The first build asks for keychain access; choose **Always Allow**.
- Without that file, builds are ad-hoc signed ("Sign to Run Locally").
- macOS ties privacy permissions (Calendar, Automation) to the code signature. **An ad-hoc build gets a new signature on every rebuild, so permission has to be granted again.** Fix: add a free Apple ID in Xcode › Settings › Accounts, then copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your team ID.
- Not sandboxed: Apple Events to arbitrary apps (Music, Spotify) aren't available to sandboxed apps. Hardened runtime is on, with the `apple-events` and `calendars` entitlements. That's enough for notarized distribution outside the App Store.

## System events APIs

| Event | API | Permission | Limits |
|---|---|---|---|
| Volume / mute | Core Audio property listeners on the default output device (`VirtualMainVolume`, `Mute`) | none | Devices without software volume (some HDMI/USB) report nothing. macOS still shows its own volume HUD. Core Audio makes tccd log a microphone check at startup; without the `audio-input` entitlement it is denied silently, no prompt, no access. |
| Brightness | Brightness keys observed via `NSEvent` monitors (system-defined events, not intercepted); value from the built-in framebuffer (`IOMobileFramebufferShim`): `IOMFBBrightnessLevel` (live nits, 16.16) and `BLNitsCap` (600 nits on the 14" M4), read with `IORegistryEntryCreateCFProperty` | none | No public API gives the macOS *slider* value on Apple silicon (`IODisplayGetFloatParameter` → kIOReturnUnsupported; slider value only via private DisplayServices/CoreDisplay). `AppleARMBacklight › IODisplayParameters › brightness` is a fixed snapshot (always 50%) — the cause of the 2026-12-13 "stuck at 50%" bug. The banner shows sqrt(nits / BLNitsCap) as a percentage: the slider is perceptual and measured light output ≈ cap × slider² (289 nits ↔ slider ~0.69; shown 70% vs slider ~67–69%). Control Center / auto-brightness changes not shown. |
| Power / charging / battery | `IOPSNotificationCreateRunLoopSource`, `IOPSCopyPowerSourcesInfo` | none | Macs without a battery: monitors stay idle. |
| Wi-Fi | `NWPathMonitor(requiredInterfaceType: .wifi)` for state, CoreWLAN for power state and SSID | Location, only for the name (opt-in button) | Without Location the banner shows no network name. Reconnect after wake is not shown. |
| Bluetooth | `IOBluetoothDevice.register(forConnectNotifications:)` + per-device disconnect notifications | Bluetooth (macOS prompt on first use) | Device type from Bluetooth class (approximate); no battery levels (not public). |

**Native volume / brightness indicator (2026-12-13).** macOS has no supported API or setting to hide its own volume / brightness indicator; on this macOS it appears just below the notch, above FOXNOTCH's banner. The only public-API way to avoid it for volume is to intercept the volume keys with a `CGEventTap` (needs Accessibility permission) and set the volume through Core Audio; brightness can't be done that way because there is no public brightness setter on Apple silicon. Implemented 2026-12-13: `SystemEvents/SystemKeyHandler.swift` (setting "Show volume only in FOXNOTCH", default on; inactive until Accessibility is granted; passes keys through for outputs without adjustable volume, for Option-only, and on any failure). Brightness keys were added later the same day through DisplayServices (see below). Disabling the system's OSD helper would be an unsafe system modification and is not an option.

**Brightness keys (2026-12-13).** With "Show brightness only in FOXNOTCH" on and Accessibility granted, `SystemKeyHandler` consumes the brightness keys and sets brightness through `DisplayBrightness` (private DisplayServices, dlopen'd); the banner then shows the exact slider value from `DisplayServicesGetBrightness`. Without DisplayServices the keys go to macOS and the banner falls back to the registry estimate (sqrt of light output).

## Activity modules

All three modules are opt-in features (Settings › Activities) that post through `Core/ActivityManager.swift`. Shared pieces: `Core/SecretStore.swift` (Keychain), `Core/Network.swift` (`Connectivity` via `NWPathMonitor`, `APIClient` with an ephemeral session and safe error messages).

### AI Usage (`Features/AIUsage`)

| Provider | Endpoint | Key | Shows | Not available |
|---|---|---|---|---|
| OpenAI API | `GET /v1/organization/costs`, `GET /v1/organization/usage/completions` (from UTC month start, 1d buckets, paged) | Admin key | Spend and tokens this month | Spend limit, remaining credit |
| Anthropic API | `GET /v1/organizations/analytics/cost` (`anthropic-beta: analytics-usage-cost-2026-08-24`, `amount` = cents as a decimal string) | Admin API key | Spend this month, complete up to `data_refreshed_at` (lags up to a few hours) | Limits, tokens (not requested) |
| OpenRouter | `GET /api/v1/key` | API key | Usage (monthly when reported, else lifetime), limit, remaining, `limit_reset` | — |
| ChatGPT / Claude.ai / Gemini app, Gemini API | none public | — | Listed as not available | Everything |

Refresh: at activation, when the tab opens (if older than 5 min), and every 30 min. Alerts only when a provider-stated limit crosses into ≥ 90 % used or 0 remaining.

### Live Sports (`Features/LiveSports`)

- Providers: `APIFootballProvider` (`/fixtures?live=all` for browsing, `/fixtures?ids=a-b-c` for up to 20 followed fixtures per request; key in `x-apisports-key`; API errors come back as HTTP 200 with an `errors` object) and `CricketDataProvider` (`/v1/currentMatches`, `/v1/match_info?id=`; the key is a query parameter by that API's design, HTTPS only, never logged).
- `LiveSportsService`: followed matches persisted in UserDefaults (match data only, no personal data), pin, selection. One poll task; next delay = refresh interval while any followed match is in play, min(15 min, start time + 1 min) for upcoming ones, none otherwise. Offline → no polls, resumes on reconnect. Finished matches are dropped 6 h after their last update.
- Staleness: `isStale` = in play and (offline, never updated, or last update older than 2 × interval + 30 s). Stale scores are dimmed with an orange dot, show "Stale"/"Not live", and no clock.
- Highlights (`LiveSportsFeature.highlight`): goal (score increase, scorer from events), red card, half time, innings break (new innings), wicket(s), full time / match ended. Only between two fresh readings, so a restart or an offline gap doesn't replay old events.
- Collapsed: football "ARS 2 | 1 CHE", cricket "IND 245/6 | 32.4 ov", 72 pt wings, priority 60 (below music).
- Team codes: CricketData gives short names; for football a heuristic (`TeamCode`) builds three letters from the name, since API-Football has no code field.
- Free-plan quotas (100 requests/day for both at the time of writing) bound how long a match can be followed at short intervals; the settings footer says so.

### Transfers (`Features/FileTransfers`)

- Watching: `DispatchSource.makeFileSystemObjectSource` (`.write/.rename/.delete`) on the folder, 300 ms debounced rescan. No timers while nothing downloads.
- Partial formats: `.crdownload` (Chromium browsers; "Unconfirmed N.crdownload" is renamed to the real name, handled as one download), `.download` bundle directories (Safari; size = sum of the bundle's files), `.part` (Firefox; finished when the final file exists with size > 0), `.opdownload` (Opera).
- Leftover partial files present at start are ignored unless they grow within 20 s or change later.
- Size sampling: 1 s while a download runs; speed is an exponential moving average of growth; "stalled" after 30 s without growth.
- Totals: `Progress.addSubscriber(forFileURL:)` on the folder; for each published progress with a `fileURL`, KVO on `fractionCompleted`. `totalUnitCount` is used as a byte total only for `kind == .file`. Without a published progress, progress is indeterminate and ETA is not shown.
- Outcome 1.5 s after the partial file disappears: finished file present → completed; otherwise stopped. Ended items stay listed for 2 minutes.
- Privacy: the app is not sandboxed, so a chosen folder is stored as a path; macOS asks for Downloads (or Desktop/Documents) access the first time (`NS*FolderUsageDescription` in Info.plist). If listing fails, the tab says how to allow access.
- Not possible with public APIs: AirDrop progress, other apps' uploads, browser downloads saved outside the watched folder.

### iPhone Live Activities (`Features/PhoneActivities`)

Investigated: no public macOS API reads iPhone Live Activities mirrored to the Mac or changes their menu-bar presentation; ActivityKit is iOS-only. Not implemented; Settings explains this and points to Live Sports / Transfers / Calendar.

**AI agent discovery (2026-12-13).** `Features/AIUsage/Agents/`: `AIAgentRegistry` (integrations), `AIAgentDiscoveryService` (install locations; `RunningProcesses` reads executable paths via libproc and skips FOXNOTCH's own child processes), `AIAuthenticationStatusService` (runs status commands with no shell, a minimal environment, an 8 s timeout and 64 KB output cap; only non-secret facts are kept), `CodexAppServerClient` (starts `codex app-server` for one query, ~1 s, then stops it), `AIAgentUsageService` (discovery at launch and on open if older than 10 min; sign-in and usage at launch, on open if older than 5 min, and every 30 min; usage older than 1 h shown as stale) and `AIAgentViews`. Measured on the M4: found codex (bundled in /Applications/ChatGPT.app, bundle id com.openai.codex), claude-code, gemini-cli and the Codex, Claude, Gemini and Perplexity apps; Codex reported plan Go and one 30-day window. Claude Code (`/usage`) and Gemini CLI (`/stats`) show usage only inside their own sessions; Gemini CLI runs as `node`, so its running state is reported as unknown.

**AI provider cards (2026-12-13).** Duplicates came from listing every part as its own agent: the Codex CLI and the Codex app (bundle id com.openai.codex, installed as /Applications/ChatGPT.app), Claude Code and the Claude app, Gemini CLI and the Gemini app each made two rows. Now `AIAgentRegistry.providers` groups parts by provider and `AIAgentUsageService` keeps one `AIProviderCard` per provider, updated in place; parts are deduplicated by resolved path. Claude Code showed "Signed out" because `claude auth status` reports only the CLI's own stored login (`loggedIn: false`), while Claude Code here is signed in through the Claude desktop app; the `oauthAccount` profile in `~/.claude.json` (Pro plan) is now used. Each CLI is also checked with `--version` ("runs"), separate from sign-in and usage. Claude limits: `ClaudeStatusLineBridge` (`FoxNotch --claude-statusline`, see main.swift) writes `rate_limits` to `~/Library/Application Support/FoxNotch/claude-rate-limits.json`; windows past `resets_at` are dropped when read. Cards show remaining %, reset countdowns, plan badge, account (middle-truncated) and the last update; older than 1 h or after a failed refresh they are marked Outdated.

**Agent task hooks (2026-12-13).** Events: Claude Code UserPromptSubmit / PostToolUse (heartbeat) / Stop / StopFailure / Interrupt / Notification (permission_prompt, elicitation_dialog, agent_needs_input) / SessionEnd, registered async in `~/.claude/settings.json`; Codex UserPromptSubmit / Stop / Interrupt / SessionEnd as a marked `[[hooks.*]]` block in `~/.codex/config.toml` (verified with `hooks/list` on a temporary CODEX_HOME: no errors, trustStatus "untrusted" until reviewed in Codex); Gemini CLI BeforeAgent / AfterAgent / Notification (ToolPermission) / SessionEnd in `~/.gemini/settings.json` (stdout `{}`; hooksConfig.enabled defaults to true in 0.68). Events land in `~/Library/Application Support/FoxNotch/agent-events/` (0700/0600) and are deleted when read; events older than 60 s update state but never pop up. Quiet limits: Claude 20 min (heartbeats), Codex/Gemini 2 h. No Codex/Gemini failure event is documented, so only Claude reports "Failed".

### System Stats (`Features/SystemStats`)

Sources, all read-only and public:
- CPU: `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` tick deltas per core (user+nice, system, idle); `getloadavg`; P/E core counts from `hw.perflevel0/1.logicalcpu`. Core order is the kernel's; we don't label cores P or E individually (no public mapping).
- Processes: `proc_listallpids` + `proc_pid_rusage(RUSAGE_INFO_V0)`. On Apple silicon `ri_user_time`/`ri_system_time` are Mach ticks: convert with `mach_timebase_info`. Other users' processes fail (~320 of ~900 here), so only the user's own are ranked. Only sampled while Performance details are showing.
- GPU: `IOAccelerator` › `PerformanceStatistics` (`Device/Renderer/Tiler Utilization %`, `In use system memory`, `Alloc system memory`), `model`, `gpu-core-count`. No temperature or clock there.
- Memory: `host_statistics64(HOST_VM_INFO64)` with Activity Monitor's categories (app = internal − purgeable; used = app + wired + compressed; cached = external + purgeable); `vm.swapusage`; `kern.memorystatus_vm_pressure_level` (1/2/4).
- Thermal: `ProcessInfo.thermalState`. Battery temperature: `AppleSmartBatteryPack` › `BatteryData` › `Temperature` (1/100 °C; ~35.5 °C on this M4). Older Macs publish `Temperature` on `AppleSmartBattery`; on macOS 27 / M4 it is only on the pack.
- Power: `IOPSCopyPowerSourcesInfo` (charge, state, time estimates; no `BatteryHealth` key on this M4, so condition is hidden), `IOPSCopyExternalPowerAdapterDetails` (rated W: the 70 W adapter reports 68), `AppleSmartBattery` `CycleCount`, `BatteryData.DesignCapacity/NominalChargeCapacity` (max capacity, capped at 100 like macOS), `Voltage` × `InstantAmperage` (battery W, signed), `PowerTelemetryData.SystemPowerIn` (adapter input, mW) and `SystemLoad` (whole-system draw, mW).
- Network: per-interface 64-bit byte counters from `sysctl` `net.link.generic.ifdata` (IFMIB_IFDATA / IFDATA_GENERAL). **NET_RT_IFLIST2 and getifaddrs now return counters truncated to 32 bits** (en0 showed 3.2 GB where netstat showed 810 GB). Speeds = Δbytes / Δuptime; a counter going backwards gives no rate. Primary interface from SCDynamicStore `State:/Network/Global/IPv4`; names from `SCNetworkInterfaceCopyAll`. Wi-Fi from CoreWLAN; `rssiValue()` costs ~2.6 ms (XPC), so Wi-Fi details refresh every 5 s; SSID needs Location access.
- Storage: `volumeAvailableCapacityForImportantUsage` (~5 ms, read every 15th sample) and `volumeTotalCapacity`.
- Not available: CPU/GPU die temperature, fan RPM and control (SMC / IOHIDEventSystem only; `ioreg` shows no fan entries on this M4).

Cost: one reading ≈ 0.3 ms (+0.5 ms with processes). Drawing dominated: SwiftUI's `.contentTransition(.numericText)` and gauge animations re-render the whole dashboard every frame (~4 ms per frame). The first version used ~60% of a core while open; now numbers update in place and gauges animate (0.25 s) only on changes ≥ 5 points: ~2.5–5% of one core while open (`FoxNotch --benchmark-stats`). Note: a benchmark window placed off-screen or behind the desktop isn't paced by the display and runs animations at ~360 fps; the benchmark uses a fully transparent on-screen window.

### Home screen (`Features/Home`)

- WidgetKit (macOS 27 SDK, `WidgetKit.swiftinterface`): the only app-side class is `WidgetCenter` (`reloadTimelines(ofKind:)`, `reloadAllTimelines()`, `currentConfigurations()`, all scoped to the calling app's own widgets) plus `ControlCenter` for the app's own controls. Nothing lists or renders other apps' widgets, so Apple's Calendar/Weather/Clock/Batteries/Reminders/Photos/Stocks/Screen Time widgets can't be embedded. The only supported route for a third-party app is to *ship* its own widget extension, which then appears on the desktop, not inside the app.
- Layout: widgets are packed in list order into the first free cell that fits (`HomeGridPacker`); widgets that don't fit are reported in the editor, never dropped from the saved layout. The grid's size sets the island's expanded size (`expandedContentWidth`/`Height`), clamped by the controller to the canvas.
- Data: `HomeDataHub` combines what visible views need (island, collapsed items, editor preview) and samples only that, every 2 s (5 s for the collapsed items), on a utility queue; disk space at most once a minute. Nothing runs while nothing is visible (checked by `--test-home`).
- Cost: SwiftUI redraws inside the island are expensive no matter how small the change (~10 ms of CPU per tick: the panel recomposites), so widgets redraw only when their content changes: clocks on the minute (or second, if seconds are shown), FOX on blink moments only (custom `TimelineSchedule`, ~0.5 redraws/s), ambient light at 6 fps only when switched on. Measured in the real app (`--debug-open-home <layout>`, 20 s, `ps` CPU time): island collapsed ~5.8%; home open 4.2–7.2% depending on the layout (runs vary by ±1.5%).
- Benchmark pitfall: in a command-line process (`RunLoop.main.run(until:)` without `NSApplication.run`) any `TimelineView` that ticks more than ~once a second makes the process spin at ~110% CPU, even for a plain `Text` and even with a visible window. Measure animated SwiftUI in the running app instead.
- Launching the app binary directly from a shell (not via `open`) makes macOS treat it as part of the terminal for privacy permissions; an EventKit request then aborts the process with `__TCC_CRASHING_DUE_TO_PRIVACY_VIOLATION__`. Use `open -n FoxNotch.app --args …` for flags that start the full app. Flags that exit before the app starts (`--test-home`, `--render-states`) are fine.
- Snapshot renders (`--render-states`): `ImageRenderer` draws `.draggable`/`.dropDestination` views as a placeholder (like `Menu`), so the editor grid render shows yellow blocks; the island renders are accurate.

### Free-positioning canvas

- Geometry lives in `Features/Home/Model/HomeCanvas.swift` (pure functions in points): `fit` (inside the canvas, at least the minimum size: 80% of the widget's smallest preset, at least 60×44), `conflicts` (overlap or closer than the spacing), `nearestFree` (candidates at neighbours' edges ± spacing plus an 8-pt grid; ties go to the higher, then left-most spot), `snapMove`/`snapResize` (6-pt threshold), `place`, `firstFree`, `tidy`.
- Dragging: `EditableWidget` keeps the drag offset in its own `@State`, so only the dragged widget's view updates per pointer event; the widget's content is an `Equatable` `WidgetCell` that isn't redrawn while moving (it is while resizing, so content reflows live). The layout model changes once on release (`HomeLayoutManager.setRect`), which also resolves overlap and records one undo step.
- Undo: every draft change goes through `HomeLayoutManager.editing`'s setter, which keeps up to 100 snapshots; changes less than 0.6 s apart (slider drags, typing) are one step; discrete actions (move, resize, add, remove, layers, tidy, reset) always start a new step.
- `ImageRenderer` can't draw views with `.dropDestination`/`.focusable`, so the editor canvas render (`9z-home-editor-canvas.png`) shows a placeholder; the island renders are accurate.

### FOX Companion reactions and 1.0 polish

- Event flow: monitors → `SystemEvent.change` → `SystemEventManager.onEvent` (before the banner's on/off check and de-duplication) → `FoxCompanion.handle` → `FoxBrain.react` → `FoxReactionQueue` → `FoxReactionBehaviour`. The brain plays a reaction on top of the planner and replans when it ends. Music: `FoxCompanion.world()` compares the music signal it already reads each frame (track id, play state) to notice a new track or a pause; no extra polling.
- Volume up/down/mute are derived in `VolumeMonitor` from the previous Core Audio values; a forced re-show (key at 100%) has no change and gets no reaction.
- The speech bubble is drawn in the fox's own Canvas (resolved `Text` with an SF Symbol), right of the fox if it fits in the panel, else left of it but clear of the island, else symbol-only, else nothing.
- Appearance: `NSApp.appearance = nil` follows macOS's automatic light/dark switching without a restart. The island panel sets `appearance = .darkAqua` so semantic colours inside it stay light-on-black in Light mode.
- `NSView.cacheDisplay` doesn't capture a sidebar's `NSVisualEffectView` (the debug Settings renders show an empty sidebar; its 15 rows and selection are there, checked through the table view). `NavigationSplitView`'s `navigationTitle` showed "Untitled" in an `NSHostingController` window even with `sceneBridgingOptions = [.title]`; the controller sets `window.title` instead.
- Release builds inside `~/Documents` (iCloud Drive) failed `codesign --verify --strict` with "Disallowed xattr com.apple.FinderInfo"; building in `$TMPDIR` avoids it. `xcodebuild` without `-destination generic/platform=macOS` built only arm64.
- Measured 2026-12-14 (debug build, MacBook Pro M4): ~4.5–4.9% CPU idle with the fox, ~5.4% with the home screen open; 84–96 MB memory. Unchanged from before the reactions (they run at 30 fps only for their 1–4 s).

### Branding assets

- The supplied logo is on pure black, so a transparent version is exact: opacity = the brightest channel, colour = pixel / opacity ("un-blending" from black); it composites back over black identically.
- At menu bar size the glow smears, so small sizes use the "mark": the shape where brightness > 0.45, closed with a 5 px kernel, dim gaps inside the ribbon filled (but not the notch cut-out, which is pure black), edges feathered 0.8 px.
- Menu bar: `NSStatusItem.variableLength` (a square item would shrink a 1.56:1 logo), `imageScaling = .scaleNone`, image size 28 × 19 pt (17 pt glyph + 1 pt margin). It is a template image (`template-rendering-intent: template` and `isTemplate = true`): only its alpha matters, and macOS tints it to match the menu bar, which follows the wallpaper as well as Light/Dark. The glyph is a line drawing: Catmull-Rom curves and the measured notch pill, in artwork pixel coordinates, stroked at 1.2 pt with round caps, drawn at 4x and downsampled. Tracing the artwork's pixels (threshold or outline of the shape) was tried first and gave ragged, broken strokes at 16–17 pt. Preview: `--render-states` › `m-menubar-icon.png`.
- macOS asset catalogs drop 3x images for macOS targets; only 1x and 2x are shipped.
- DMG volume icon: a read-write image with `.VolumeIcon.icns` (made with `iconutil` from the app icon) and `SetFile -a C` on the volume root, then converted to UDZO.
- Finder and the menu bar may show the old icon until the icon cache refreshes (touching the app bundle, or logging out and in).

### FOXNOTCH's menu on the fox

- No `NSStatusItem` at all, so nothing is left behind in the menu bar. FOXNOTCH stays an agent app (`LSUIElement`): no Dock icon, launch at login unchanged.
- Making the fox clickable without blocking the menu bar: the island panel keeps `ignoresMouseEvents` on except while the pointer is over the island or over the fox's body (`IslandCompanion.interactionRect()`, the fox's current pose plus a few points). The existing global mouse-moved monitor decides; while the pointer is over the fox the 20 Hz tracking timer also runs, because the fox can walk away from a still pointer. `IslandContainerView.hitTest` returns itself over the fox (outside the island), so the island's hosting view doesn't get those clicks.
- The menu is shown with `NSMenu.popUpContextMenu(_:with:for:)` from `rightMouseDown` (mouse right button and trackpad secondary click) and from a Control-click in `mouseDown`. That works from a non-activating panel of an inactive app; menus are drawn above the island's window level and AppKit keeps them on screen, so they're never clipped by the island or the screen edge. Right-clicks on the fox never reach the island's tap handler, so they can't open it.
- The panel is forced dark (the island is black), and a context menu inherits the view's appearance, so the menu sets `appearance` to the app's (Light/Dark/System setting) itself.
- A plain click on the fox is swallowed (it used to fall through to the empty menu bar under it; there's no public way to pass one click through and keep the next).
- Pausing the fox swaps its `TimelineView` for a single still `Canvas` of its last pose: no frames, no reactions, no greeting until resumed.
- Measured with music playing (fox dancing): ~9.6% CPU, ~103 MB, as before the change; the hit test is a rectangle check on pointer moves.

### Light and Dark island

- Tokens are `Color(nsColor: NSColor(name:dynamicProvider:))`: SwiftUI resolves them from the view's appearance / `colorScheme` (verified with `ImageRenderer` and `.environment(\.colorScheme, …)`; `--render-states` writes every island state in Dark and, under `light/`, in Light). Call sites didn't change: `Theme.primaryText` etc. just became appearance-aware.
- The island panel used to set `appearance = .darkAqua` and the root view `.preferredColorScheme(.dark)`. Both are gone; the panel inherits `NSApp.appearance`. `nil` (System) follows macOS live; AppKit re-resolves the colours and SwiftUI redraws in place (no rebuilt views, so no flicker).
- Dark is pixel-identical to before: translucent whites that didn't match a token exactly use `Theme.wash(opacity)` (white at that opacity on dark, black at 0.75× on light). Diffed the dark renders against the previous build: identical except the animated visualizer bars.
- Contrast checks in `--test-fox`: light text > 12:1 on the light surface, highlight purple > 4.5:1, status colours > 3:1.
- `ImageRenderer` can't draw the Home Screen editor's canvas (drag-and-drop, focus) and shows a placeholder in both modes; that render is not a check.

## Notifications settings

- Telling an iPhone, iPad or Mac from an accessory uses the Bluetooth class of device that IOBluetooth reports (`deviceClassMajor`: 0x02 phone, 0x01 computer; iPads report as computers) plus the device name as a fallback. Public API, no extra permission beyond Bluetooth. A device that reports neither (rare) counts as an accessory and can still be muted individually.
- The paired-device list in Settings › Notifications comes from `IOBluetoothDevice.pairedDevices()`. It is only read once Bluetooth permission is granted, so opening Settings never triggers the permission prompt by itself.
- Continuity / Handoff / Personal Hotspot traffic doesn't always surface as a Bluetooth connect event; FOXNOTCH only sees what IOBluetooth's connect notifications report, so not every phone link will produce (or need muting of) a banner.
- macOS offers no API to show or hide FOXNOTCH's banners in Notification Center's Focus filters: these are island banners drawn by FOXNOTCH, not `UNUserNotificationCenter` notifications, so Focus modes don't silence them. "Only critical alerts" is FOXNOTCH's own equivalent.
- Hiding a kind never stops its monitor (except volume/brightness, whose monitors are tied to taking over the keys). The monitors are event-driven (IOKit power notifications, `NWPathMonitor`, IOBluetooth notifications), so keeping them running costs nothing measurable at rest.

## Island keyboard focus and swipes

- The island is a `.nonactivatingPanel` `NSPanel`: it can be the key window (receive keys) without activating FOXNOTCH, so the app you're using stays frontmost. `canBecomeKey` is true only while the island is open; FOXNOTCH makes it key after a click inside it (`sendEvent`) or when opened with its shortcut. AppKit has no public call to resign key on request; ordering the panel out and straight back in (while it can't become key) hands keyboard focus back to the active app. This happens within one run-loop pass, so it shouldn't be visible, but this hasn't been verified on hardware.
- Keys arrive at `NSWindow.keyDown` only after every responder (SwiftUI's hosting view, text fields, focused controls) declined them, so handling ← / → there never takes them from a text field or a control that uses them.
- Swipes are read from `.scrollWheel` events with `phase` / `momentumPhase` (trackpads only; `hasPreciseScrollingDeltas`). `scrollingDeltaX < 0` means the content moves left, which with natural scrolling is the fingers moving left. Following the content (not the fingers) matches Safari's page swipes and the user's scroll direction setting.
- macOS's own "swipe between pages" gesture (`NSEvent.trackSwipeEvent`) needs the system setting "Swipe between pages" and is meant for full-window page navigation; reading scroll phases works regardless of that setting and lets content that scrolls sideways keep its gestures.
- SwiftUI's `ScrollView` on macOS is backed by an `NSScrollView`, found by hit-testing the hosting view; a document wider than its clip view means the content scrolls sideways, and the swipe is left to it.

## Increase Contrast and the welcome

- FOXNOTCH sets `NSApp.appearance` to a named `.darkAqua` / `.aqua` (or nil for System). Whether AppKit then substitutes the high-contrast variant under Increase Contrast isn't documented, so `Theme`'s high-contrast colours check both the drawing appearance's name and `NSWorkspace.accessibilityDisplayShouldIncreaseContrast` (cached in `Theme.increasesContrast`, updated on `accessibilityDisplayOptionsDidChangeNotification`). To make every window resolve its dynamic colours again, `AppearanceManager` sets the opposite appearance and then the chosen one in the same run-loop turn (no frame is drawn in between). Unverified on hardware as of 2026-12-17.
- The welcome window forces `.darkAqua` regardless of the app appearance (brand moment, white text on deep black). Grouped `Form`s inside it use `.scrollContentBackground(.hidden)` to sit on the black.
- Opening System Settings › Accessibility › Display uses `x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Display`; if a macOS version ignores the anchor it opens Accessibility.

## Permissions in the welcome

- Accessibility (`AXIsProcessTrusted`) has no "denied" state: an app is trusted or not. FOXNOTCH records when it has shown the prompt (`askedAccessibilityForVolumeKeys`) and from then on shows a missing grant as "Not allowed", with a button that opens System Settings instead of prompting again.
- The volume/brightness key takeover asks for Accessibility once by itself (`requestAccessibilityOnce`). On a new install that used to happen at launch, before anything explained it; now `Permissions.defersAutomaticPrompts` holds it while the welcome is open, and System Events' 2-second retry asks after setup ends (only if still needed and never asked).
- Calendar and Location prompts appear only from their buttons; after a refusal their status is `.denied` and the button opens System Settings, so macOS never re-prompts. Bluetooth and Automation are asked by macOS itself when first used; FOXNOTCH only shows status / opens settings.
- Live previews in the welcome reuse each feature's `makeExpandedView()`. They run while visible (System Stats samples only while its view is on screen, as in the island).

## AI usage sources

Checked against the real tools installed in the cloud container; versions noted. All reads are read-only.

- **Claude Code 2.1.351, `get_usage`:** run `claude --print --input-format stream-json --output-format stream-json --verbose --no-session-persistence --tools "" --strict-mcp-config --mcp-config '{"mcpServers":{}}' --setting-sources "" --settings '{"disableAllHooks":true}'`, send `initialize`, then `{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage"}}`. The answer has `subscription_type`, `rate_limits_available` and `rate_limits` (`five_hour`, `seven_day`, `seven_day_opus`, `seven_day_sonnet`, each `utilization` 0–100 and `resets_at`). Signed out: `rate_limits_available:false`, `rate_limits:null`. Other internal keys in the binary are ignored. Signed-in output not yet seen.
- **Claude Code transcripts:** `~/.claude/projects/<folder>/*.jsonl` (also `~/.config/claude/projects`). Assistant lines carry `message.id`, `requestId` and `message.usage` (`input_tokens`, `output_tokens`, `cache_read_input_tokens`, `cache_creation.ephemeral_5m/1h_input_tokens`, `output_tokens_details.thinking_tokens`, `server_tool_use.web_search_requests`, `speed`, `inference_geo`). One response is repeated once per content block, so it is deduped by message id + request id. `<synthetic>` lines are skipped.
- **Codex 0.178.0:** `codex app-server generate-json-schema` gives the official schemas. `account/rateLimits/read` returns `rateLimits` plus `rateLimitsByLimitId` (`codex` is the main bucket), with `primary`/`secondary` `{usedPercent, windowDurationMins, resetsAt}` (Unix seconds), `planType`, `credits` and `individualLimit`. Account token usage returns `dailyUsageBuckets`. Signed out: `account/read` → `{"account":null,"requiresOpenaiAuth":true}`. Rollout logs `~/.codex/sessions/**/rollout-*.jsonl` (and `archived_sessions`): `session_meta`, `turn_context`, `event_msg` `token_count` (`total_token_usage`, `last_token_usage`, `rate_limits`), `token_usage_record`. Cached input is part of input, reasoning part of output.
- **Gemini CLI 0.74.0:** `~/.gemini/tmp/<project>/chats/session-*.jsonl` is append-only: a metadata line, then messages with `tokens {input, output, cached, thoughts, tool, total}`. A reply is appended again once its tokens arrive (deduped by id). Older versions write whole `session-*.json` files.
- **OpenCode 1.19.6:** SQLite `~/.local/share/opencode/opencode.db`, table `message` (`data` JSON: `role`, `modelID`, `providerID`, `tokens {input, output, reasoning, cache {read, write}}`, `cost`, `time.completed`). Opened read-only (`SQLITE_OPEN_READONLY`).
- **Cursor:** no local token or quota data; its usage is on private account pages, so unsupported.
- **Prices:** Claude prices from the official pricing page (2026-12-17) in `AgentPricing`. OpenAI and Google pricing hosts were not reachable from the cloud session, so no prices are encoded for them.
- **Archive:** `Application Support/<app>/agent-usage/archive.json` (folder 0700, file 0600): day buckets, seen keys and file cursors only, no text. A file whose inode changes or that shrinks is re-read; keys prevent double counting.

## Energy: Low Power Mode and "unseen"

- **Low Power Mode:** `ProcessInfo.processInfo.isLowPowerModeEnabled` (macOS 12+), with `Notification.Name.NSProcessInfoPowerStateDidChange` posted on an arbitrary thread (observe with `queue: .main`). Public API, no entitlement.
- **Nobody can see the island:**
  - `NSWorkspace.screensDidSleep` / `screensDidWake`.
  - `sessionDidResignActive` / `sessionDidBecomeActive` (fast user switching; the lock screen also resigns the session).
  - `didWake`.
  - The screen saver's distributed notifications `com.apple.screensaver.didstart` / `didstop` (widely used, not formally documented; harmless if they stop arriving).
- **Timeline schedules:** `TimelineView(.animation)` follows the display link. Custom schedules (the fox's) and `.periodic` run on timers and keep firing while the displays sleep, which is why the fox and Home's ambient light now check `EnergyMonitor.animationsRunning`.
- **Observed properties:** assigning a value to an `@Observable` property invalidates its readers even when the value is equal. Compare before assigning in samplers.
- **Not used: window occlusion** (`NSWindow.occlusionState`). A non-activating status-level panel could be reported occluded while visible, which would freeze the island. Fullscreen apps and other Spaces therefore don't pause animations.

## Agent task monitoring

Checked against real files and the real tools in the cloud container (Claude Code 2.1.351, Codex 0.178.0, OpenCode 1.19.6). Cursor is not available there.

- **Claude Code transcripts** (`~/.claude/projects/<folder>/<session>.jsonl`; sub-agents in `<session>/subagents/`, not sessions):
  - A turn opens with a user line (string or text blocks; `origin.kind` `human`). It closes with an assistant line whose `stop_reason` is `end_turn` / `stop_sequence` / `max_tokens` / `refusal`.
  - The same reply can repeat its end line once per content block; it counts once because the turn is already closed.
  - Interruption: a user text block `[Request interrupted by user]` (also `… for tool use]`).
  - Failure: an assistant line with `isApiErrorMessage: true`, model `<synthetic>`, `error` (seen: `rate_limit`; `apiError` `usage_limit_reached`).
  - Not turns: `isMeta` lines (skills), `isCompactSummary` lines (after compaction), `isSidechain` lines (sub-agents), `<command-name>` / `<local-command-…>` lines.
  - Other line types seen (ignored): `attachment`, `system` (`stop_hook_summary`, `compact_boundary`), `last-prompt`, `custom-title`, `mode`, `queue-operation`.
  - Permission prompts are not written to the transcript: "Needs you" for Claude comes only from the Notification hook.
- **Claude Code session registry:** `~/.claude/sessions/<pid>.json` has `pid`, `sessionId`, `cwd`, `status` (seen `busy`), `updatedAt`… FOXNOTCH reads only `pid` and `sessionId`. Next to it are `<pid>.<hash>.key` files: never opened. The `status` values aren't documented, so they aren't used.
- **Codex rollout logs:** `event_msg` payload types confirmed in the 0.178.0 binary: `task_started`, `task_complete`, `turn_aborted` (reason `interrupted`), `exec_approval_request`, `apply_patch_approval_request`, `request_user_input`, `error`, `stream_error`. Whether approval requests are written to the rollout file is unverified (harmless if not). The app-server's `TurnStatus` is `completed | interrupted | failed | inProgress`.
- **OpenCode 1.x:** an assistant `message.data` with `time.completed` null is being written; `finish` `tool-calls` / `unknown` means the loop goes on; another `finish` ends the task. `error.name` `MessageAbortedError` means the user stopped it; others (`APIError`, `ProviderAuthError`, `UnknownError`, `MessageOutputLengthError`) are failures. Names confirmed in the 1.19.6 binary; a real database with these rows not yet seen.
- **Cursor:** `~/.cursor/projects/<slug>/agent-transcripts/…jsonl`, `role` lines and `{"type":"turn_ended","status":…}` (as vorssaint-utils documents). **Unverified**; the folder's slug isn't turned back into a name (ambiguous).
- **FSEvents:** `kFSEventStreamCreateFlagFileEvents` gives per-file paths. Appends can be delayed, so a 3-second check runs while a turn is open (stat only, reading just the new bytes). Dropped events (`MustScanSubDirs`, `UserDropped`, `KernelDropped`) trigger a full look at recent logs.
- **Gemini CLI** chats have no turn-end marker, so Gemini tasks come from its hooks only.

## Focus timer: keeping time

- **Wall clock, not ticks:** a session stores `elapsedBeforePause` and `resumedAt`; the time left is computed from `Date()`. Nothing counts seconds in the model.
- **The end:** a one-shot `DispatchSource.makeTimerSource` scheduled with `wallDeadline:` (wall-clock time, which keeps counting through system sleep, unlike `deadline:`, which follows uptime), leeway 250 ms. `NSWorkspace.didWakeNotification` also checks for an end that passed during sleep.
- **Views:** `TimelineView(.periodic(from:by: 1))` anchored to whole seconds before the end, so the displayed second changes exactly on time; only while running and `EnergyMonitor.animationsRunning`.
- **macOS notification:** `UNUserNotificationCenter` (public), the same authorization as the AI task notification; FOXNOTCH posts only its own.

## SwiftUI: scope animations that must not move geometry

- `.animation(_:value:)` animates every animatable change in its subtree during any transaction where `value` changed, including `.frame` sizes and shape radii, and it overrides an outer `.animation`.
- An early version of the island glow had `.animation(.easeInOut(duration: 0.9), value: mood)`. The mood changes in the same transaction as the island's layout (expanded → idle), so on collapse and dismissal the blurred glow (blur 26) shrank over 0.9 s while the island sprang shut. The lagging wide purple layer lit the menu bar and the top of the screen.
- The scoped colour and opacity animations now use the island's own `controller.animation` (spring, Reduce Motion aware) instead of a fixed 0.9 s ease. The glow therefore responds in the same transaction as the island and finishes with it. A separate, slower clock had made it feel delayed and let it outlast a collapse. The end of breathing uses the island animation too.
- The fix uses `animation(_:body:)` (macOS 14+), which scopes the animation to the colour and opacity modifiers inside the block. Frame and radii now follow only the island's own animation, so the glow stays exactly as wide as the island at every frame.

## FOX Companion signals

- **Mac idle time:** `CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)` returns seconds since the last input of any kind. It needs no Input Monitoring or Accessibility permission and installs no event tap. It is read every 20 s on CoarseClock, never per frame.
- **Charging at launch:** `IOPSCopyPowerSourcesInfo` with `IOPSGetProvidingPowerSourceType` (equal to `kIOPMACPowerKey`) is read once. After that, the existing charger events keep the state current.
- **AI agents:** the fox reads `IslandController.liveActivities` for the `.aiTasks` indicator and its state (active or completed). No feature types are involved.

## Focus distraction control

- **Other apps:** `NSRunningApplication.hide()` returns whether the request was sent (not that the app is hidden), so FOXNOTCH says "hidden" only after it returns true. It needs no permission; the app is not sandboxed. Hidden apps keep running and still post notifications.
- **Watching:** a single `NSWorkspace.didActivateApplicationNotification` observer runs only while a focus session is guarded (paused included). There is no polling.
- **Silencing notifications:** there is no public API to turn macOS Focus/Do Not Disturb on, or to read or block other apps' notifications. The supported route is the Shortcuts "Set Focus" action, run with `/usr/bin/shortcuts run <name>`; `shortcuts list` fills the pickers. Allowed people (calls, messages) and apps are configured in that macOS Focus, in System Settings › Focus (`x-apple.systempreferences:com.apple.Focus-Settings.extension`).
- **Not possible:** blocking websites in other browsers (that would need a browser extension, a Network Extension content filter or editing `/etc/hosts`, all out of scope), and minimizing other apps' windows without Accessibility. FOXNOTCH hides apps instead.

## Full-screen break overlay

- **Covering the screen:** use a borderless `NSWindow` per `NSScreen`, at level `.screenSaver` (above the island panel's main menu + 3). Set `collectionBehavior` to `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]` so it also covers full-screen apps' spaces. Override `canBecomeKey` so Esc reaches it (`keyboardShortcut(.cancelAction)`).
- **Blur:** use `NSVisualEffectView` with `blendingMode = .behindWindow`, material `.fullScreenUI`, dark appearance, and a black 38% dim above it in SwiftUI. This is the system's live blur of what lies behind; no screen capture is involved (so no Screen Recording permission is needed).
- **Blocking:** the windows swallow the clicks. `NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication]` is a valid combination: `disableProcessSwitching` needs `hideDock` or `autoHideDock`, and invalid combinations raise an exception. These options only apply while FOXNOTCH is the active app, so it calls `NSApp.activate()` first and restores the previous options on hide. Force Quit (⌥⌘⎋) stays available on purpose.
- **Displays:** `NSApplication.didChangeScreenParametersNotification` rebuilds one window per current screen without fading. The countdown reads the same wall-clock session, so nothing resets.
- **Not verified yet:** two behaviours need checking on a Mac. One is whether an LSUIElement (accessory) app's `presentationOptions` hide the menu bar on every display. The other is whether behind-window blur works in every Space.

## Reordering the Apps tiles

- Drag and drop uses a SwiftUI `DragGesture` added with `simultaneousGesture` to each tile's `Button`, not `onDrag`/`onDrop`: NSItemProvider drag sessions are a poor fit for a non-activating panel and give no control over the live layout.
- Slots are computed from the grid's fixed tile size, so no geometry readers are needed. If the island's tile size changes, `AppsLauncherGrid.tileSize`/`spacing` must follow.
- macOS may deliver the button's mouse-up action after a drag ends over the tile. The grid ignores a click while a drag is active or within 0.3 s after one. If this proves unreliable on the Mac, the fallback is replacing the Button with `DragGesture.exclusively(before: TapGesture())`.
