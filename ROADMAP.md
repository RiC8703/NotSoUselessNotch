# NotSoUselessNotch: Roadmap

Goal: a native macOS app that matches **Needle** (needlemac.com) feature for feature. That means a notch music island, a glass now-playing player on the lock screen, and animated word-by-word lyrics from LRCLIB on the lock screen and desktop.

Research date: 2026-11-21. Needle for Mac was at v1.2 (19 Nov 2026).

---

## 0. Research summary

### What Needle does (from its site and changelog)

| Area | Behavior |
|---|---|
| **Island** | The notch turns into a player. Hover to peek at the song, click to open the full player. Since v1.1 it is bigger, uses liquid glass and has bigger buttons. Island size and the "heart" button are configurable. Since v1.2 it springs open with a bounce, and in Glass mode the edges catch the light in color. Clicking the notch with nothing playing opens the player, and Play starts music. Macs without a notch get a floating oval just under the top edge. Trackpad haptics fire on hover and while dragging sliders. |
| **Island extras** | AirPods connect with battery level, volume and brightness sliders, a 6-hour weather view one swipe from the song, and calendar ("the big island"). |
| **Lock screen** | A liquid-glass player under the clock with play, pause and skip, no unlock needed. Click the cover to show it full size (the whole lock screen takes the cover's colors). Click again for full-screen lyrics. There are 7 clock faces, the clock typeface can be set to glass, and it works over live wallpapers. |
| **Lyrics** | From **LRCLIB** (title, artist and length are sent). Word by word, on the lock screen or desktop. **Five styles: Lines, Big Words, Lens ("each word comes into focus as it is sung"), Stars ("lyrics drawn as constellations"), Terminal ("typed out line by line, like code").** Backgrounds are black, white, cover or aura. Word colors come from the album or are user-picked. The screen stays awake while lyrics play. If a song has no lyrics, it says so. |
| **Desktop** | Turntable (a spinning record with the sleeve beside it), Sleeve (the record slides out of its cover), Aura (cover in a glow with player and lyrics beside it), and Live wallpapers (12 scenes that react to the beat). |
| **Beat Glow Rim** | Light runs around the screen edge to the music, also on the lock screen. It listens to system audio output. |
| **Other** | 90+ painted wallpapers, "Michael" the keycap mascot plus keyboard sounds, Face Unlock (beta), a listening diary, a weekly recap, in-notch updates and a "What's New" view. |
| **Players** | Spotify and Apple Music only. Permissions include **Automation** for Spotify/Music, which strongly suggests it talks to them over AppleScript or Scripting Bridge, not MediaRemote. |
| **Requirements** | Apple silicon, macOS 14+, notarized. One-time $11.99, 2-day trial, up to 2 Macs. |

### Reference implementations

| Repo | Useful for | Caveats |
|---|---|---|
| [6gx42o/Canopy](https://github.com/6gx42o/Canopy), Swift/SwiftUI, about 2.2k LOC | A clean native skeleton: notch `NSPanel` sizing via `auxiliaryTopLeftArea/RightArea`, MediaRemote bridge, LRCLIB fetch and LRC parse, album-art color extraction, menu-bar app, `--snapshot` render mode. | **Its "lockscreen widget" is not on the lock screen.** It is a desktop-level panel (`desktopIconWindow + 1`) styled to look like one. Lyrics are line-level only. Its `MediaRemote` direct calls are **blocked for third-party apps since macOS 15.4** (see §2). There is no LICENSE file, so read it for ideas and don't copy-paste. |
| [n1h4r1k4/needlex-mac](https://github.com/n1h4r1k4/needlex-mac), Tauri + Rust + Swift helper | **The real lock-screen technique** (SkyLight spaces), AppleScript player polling, robust LRCLIB matching, the same lyric style names as Needle. | Not native. There is no LICENSE, so treat it as all rights reserved. Learn the technique and don't copy code. |

### The core technical secret: drawing on the lock screen

From needlex-mac `mac.rs`/`lock.rs`, also the approach used by other lock-screen music apps:

1. Detect a lock by polling `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"]` (250 ms), or by observing the distributed notifications `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked`.
2. On lock, create a borderless, transparent, non-activating `NSWindow` with:
   - `level = 2010` (above loginwindow's 2001–2004)
   - `canBecomeVisibleWithoutLogin = true`
   - collection behavior `[.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]`
3. `dlopen` `/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight` and:
   - `cid = SLSMainConnectionID()`
   - `space = SLSSpaceCreate(cid, 1, 0)`
   - `SLSSpaceSetAbsoluteLevel(cid, space, 400)`. 400 sits above the lock screen's 300 (the "NotificationCenterAtScreenLock" level).
   - `SLSShowSpaces(cid, [space])`
   - `SLSSpaceAddWindowsAndRemoveFromSpaces(cid, space, [windowNumber], 7)`
4. `orderFrontRegardless()`. Destroy the window or space on unlock.
5. Input: the lock window ignores mouse events by default. A ~40 ms loop turns on hit-testing only while the cursor is over buttons. Fade the overlay away when the user starts typing a password or moves to the bottom (login field).

> **✅ Spike confirmed (2026-11-22, macOS 27.2.1; spike code removed, see commit `3828d47`):** the card appeared about 30 ms after the lock, clicks reached it, and it worked again on a second lock with the same space. Notes:
> - `SLSShowSpaces` and `SLSSpaceAddWindowsAndRemoveFromSpaces` act as **void**. Their return register is garbage, so don't check it.
> - `SLSCopySpacesForWindows` doesn't report custom spaces. After a successful move it returns `[]`, while a normal window returns e.g. `[19, 1]`.
> - With a small, card-sized window there was no need for the click-through toggling loop. That loop is only needed once the window covers the full screen.
>
> **✅ Glass player + big cover shipped (2026-11-22):** a full-screen transparent window. A 40 ms loop turns mouse input on only over the card (or the whole screen in big-cover mode).
> - **Typing detection while locked:** `CGEventSourceSecondsSinceLastEventType(…, .keyDown)` is **frozen** while the screen is locked (secure input) for both `.hidSystemState` and `.combinedSessionState`. What works: the IOKit `IOHIDSystem` → `HIDIdleTime` value resets near zero, and the mouse hasn't moved or clicked for 300 ms → it's the keyboard.
> - **Lock-screen glass:** the system blur can't see the lock wallpaper. Read `NSWorkspace.desktopImageURL` **at launch** (folder permission prompts can't be answered while locked), crop and blur it under the card, and fall back to blurred cover art if the file is missing.

This uses a private API. It can break with any macOS update, so it must be feature-flagged and fail gracefully. It also rules out the Mac App Store; distribute with Developer ID and notarization, as Needle does.

---

## 1. Tech stack decision

**Native Swift 6 + SwiftUI + AppKit.** Needle is notarized and Apple-silicon-only, and v1.1 added "liquid glass". Both point to native. Tauri/WebGL (needlex) works but makes the glass and lock-screen work harder.

- Target **macOS 14+**. Use SwiftUI `.glassEffect()` / `GlassEffectContainer` on **macOS 26**, with an `NSVisualEffectView` / material fallback on 14–15.
- Use an Xcode project (not SwiftPM-only), so entitlements, the Info.plist (`LSUIElement`, usage strings), the sandbox setting (**off**) and notarization are easy.
- Metal / `TimelineView` + `Canvas` for lyric effects, Beat Glow and live wallpapers.
- Use Sparkle for updates (Needle shows updates in-notch, which you can build on top of Sparkle's appcast).

### Proposed module layout
```
App/            AppDelegate, menu-bar item, onboarding, settings window
Core/
  Players/      PlayerSource protocol, SpotifySource, MusicSource, (MediaRemoteAdapterSource)
  NowPlaying/   NowPlayingStore (@Observable), playback clock interpolation
  Lyrics/       LRCLIBClient, LRCParser, TitleCleaner, Matcher, LyricsCache, WordTimer
  Color/        Palette extraction (dominant + vibrant + aura gradient)
  Audio/        SystemAudioTap (Core Audio process tap) → FFT / beat detector
  System/       LockMonitor, SkyLight bridge, Displays/Notch metrics, Haptics
Surfaces/
  Island/       IslandWindow, collapsed/peek/expanded views, notch shape, floating oval
  Tray/         DragWatcher, TrayStore, TrayItem, TrayView, drag-out sources
  LockScreen/   LockWindow, clock faces, glass player, big cover, full lyrics
  Desktop/      DesktopWindow (desktop level), Turntable, Sleeve, Aura, Live wallpapers
  Lyrics/       LinesStyle, BigWordsStyle, LensStyle, StarsStyle, TerminalStyle
  BeatGlow/     Edge rim renderer
Settings/       SettingsStore, searchable settings UI
```

---

## 2. Phase 1: Foundations (week 1)

- [ ] Xcode project: `LSUIElement=YES`, hardened runtime, not sandboxed, Developer ID signing.
- [ ] Menu-bar item (a record icon) with Settings, Check for Updates and Quit.
- [ ] `NSAppleEventsUsageDescription` plus `com.apple.security.automation.apple-events`.
- [ ] **Now-playing layer** behind a `PlayerSource` protocol:
  - **SpotifySource / MusicSource** via AppleScript/JXA or ScriptingBridge. Use the distributed notifications `com.spotify.client.PlaybackStateChanged` and `com.apple.Music.playerInfo` for instant track changes, plus light polling of `player position`. Controls are `playpause`, `next track`, `previous track`/`back track`, and `set player position`. This matches Needle (Spotify + Music, Automation permission).
  - Artwork: for Spotify, `artwork url of current track` (640 px) → download. For Music, `raw data of artwork 1 of current track`. Optionally fall back to the iTunes Search API for hi-res covers.
  - *(Optional, beyond Needle)* support "any player" via [`mediaremote-adapter`](https://github.com/ungive/mediaremote-adapter). Since macOS 15.4, `MRMediaRemoteGetNowPlayingInfo` returns nothing for non-Apple processes; the adapter runs through `/usr/bin/perl`, which is entitled. Canopy's direct `dlopen` approach will **not** work on current macOS.
- [ ] **Playback clock:** store `(elapsed, timestamp, rate)` and interpolate every frame with `CACurrentMediaTime`. Lyric animation depends on sub-50 ms accuracy, so never wait for a poll.
- [ ] **Palette extraction** from artwork: dominant, vibrant and dark colors plus a 3–4 stop aura gradient. Canopy's `ColorExtractor.swift` shows the idea; k-means on a 32×32 downsample is better.

**Done when:** a debug window shows the live title, artist, art, palette and a smoothly ticking progress for Spotify and Music.

---

## 3. Phase 2: Notch island (weeks 2–3)

- [ ] Notch metrics: `NSScreen.safeAreaInsets.top`, `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` → notch width and height. Without a notch, show a **floating oval** under the top edge.
- [ ] `NSPanel` (borderless, non-activating) at level about 26 (above the menu bar), `[.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]`, transparent.
- [ ] A custom `NotchShape` with concave top "ears" and an animatable corner radius. Morph between sizes with `.spring(response:0.4, dampingFraction:0.7)` for the v1.2 bounce.
- [ ] States:
  - **Idle**: blends exactly into the notch.
  - **Playing (collapsed)**: a small cover on the left, an animated EQ or a spinning headphone/record on the right.
  - **Peek (hover)**: slightly wider, showing title and artist.
  - **Open (click)**: large cover, title/artist, scrubbable progress, prev/play/next, heart (Spotify "save", Music "love"), and pages (Player ↔ Weather ↔ Calendar) via a horizontal swipe.
- [ ] Glass mode: `.glassEffect(.regular.tint(palette.primary))` on macOS 26, plus an angular gradient stroke on the rim tinted with album colors ("edges catch the light in colour"), with material fallback on 14–15.
- [ ] Haptics: `NSHapticFeedbackManager.defaultPerformer.perform(.alignment, …)` on hover-enter and on slider detents.
- [ ] Mouse tracking: a global `NSEvent` monitor to detect hover over the notch region without stealing clicks from the menu bar.
- [ ] Settings: island size (S/M/L), shape (notch/oval), heart on/off, display picker.
- [ ] Extras (can be deferred): AirPods connect with battery (IOBluetooth + `ioreg` battery keys), volume and brightness HUD sliders, weather (MET Norway or Open-Meteo + CoreLocation), calendar (EventKit).

---

## 3b. Phase 2b: Notch file tray (week 3–4)

This one isn't from Needle; it's our own addition, and Canopy has a basic version. Drag a file toward the notch and the island opens into a tray. Drop the file and it stays there, then drag it back out to any app or folder.

### User flow
1. You start dragging a file (from Finder, the desktop, Mail, a browser image and so on).
2. As soon as the drag starts, the notch shows a small hint ("drop here" glow). When the cursor gets within ~60 px of the notch, the island opens into the **tray** with a dashed drop zone.
3. Drop the file: it appears as a thumbnail with its name and a little landing bounce. The island collapses back, and a small badge (📎 3) shows how many files are held.
4. Later, hover or click the notch → open the tray → drag a file out to Finder, Mail, Slack, a browser upload field and so on.
5. Once a drag-out succeeds, the file **leaves the tray** (hold ⌥ to keep it). There's also a × per item, "Clear all", and a right-click menu: Show in Finder, Quick Look (space), Copy, Share, AirDrop.

### Technical design
- [ ] **Spotting the drag before it reaches the notch:** the collapsed island is tiny and sits on the hardware notch, so normal drag-and-drop alone feels hard to hit. Add a `DragWatcher`:
  - Use `NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp])` together with `NSPasteboard(name: .drag).changeCount`. A new changeCount during a drag that contains `.fileURL` (or file promises) means "a file drag is in progress".
  - When that's true and the cursor is close to the notch, grow the island panel into an invisible, larger **drop zone** (about 400×160) so the drop is easy to hit. Shrink it back on mouse-up.
- [ ] **Receiving drops:** an `NSView` subclass in the island registers `registerForDraggedTypes([.fileURL, .URL, .tiff, .png, .string, NSFilePromiseReceiver.readableDraggedTypes…])` and handles `draggingEntered/Updated/Exited/performDragOperation`. Plain AppKit drag handling is more reliable here than SwiftUI `.onDrop` in a panel that never becomes active. Return `.copy` from `draggingEntered` so the Finder cursor shows "+".
- [ ] **What actually gets stored** (`TrayItem`):
  - **Real files** (Finder): keep a **reference**, not a copy, saved as a bookmark (`url.bookmarkData()`). The file can then be renamed or moved and still be found. Show "missing" if it's deleted. Holding ⌘ while dropping makes a copy instead.
  - **File promises** (e.g. images from Safari or Photos, Mail attachments): receive them with `NSFilePromiseReceiver` into the app's tray folder: `~/Library/Caches/<bundle-id>/Tray/<uuid>/`.
  - **Text, links, raw images**: save them as `.txt`, `.webloc` or `.png` files in that same folder, so everything in the tray is a file you can drag out.
  - Copies made by the app are deleted when they leave the tray, on "Clear all", and on a cleanup at launch. Original files are **never** deleted or moved; the tray just forgets them.
- [ ] **Temporary by default:** items expire after a setting (1 h / 1 day / never; default 1 day) and are dropped on quit unless "keep tray between launches" is on. Save the tray list (bookmarks + metadata) as JSON in Application Support.
- [ ] **Dragging out:** each tray tile is an `NSDraggingSource`. Write the item's file URL to the pasteboard; dragging several selected tiles writes several URLs. Handle `draggingSession(_:endedAt:operation:)`: if the operation isn't `.none` (and ⌥ isn't held), remove the item with an animation. If you drop on the Trash, delete only the copies the app made.
- [ ] **Thumbnails:** `QLThumbnailGenerator` for previews (images, PDFs, videos) and `NSWorkspace.shared.icon(forFile:)` as fallback. Quick Look panel via `QLPreviewPanel` on space.
- [ ] **Island integration:**
  - The tray is a page in the open island next to Player, Weather and Calendar.
  - If music is playing, the tray appears as a row under the player instead of replacing it.
  - While the tray holds files, the collapsed island shows a count badge on the side that the music doesn't use.
  - Spring animations to match the rest of the island; a haptic tap when a drop lands.
- [ ] **Edge cases:** dropping folders (show a folder icon and count), huge drops (cap at ~50 items, scroll horizontally), duplicate drops (ignore the same file twice), multiple displays (the drop zone follows the island's screen), and full-screen apps (the island must still appear when a drag comes near the top).
- [ ] **Settings:** tray on/off, how long items stay, reference vs copy by default, remove after drag-out on/off, keep between launches.

**Done when:** you can drag 3 files from Finder onto the notch, lock and unlock the Mac, open the tray, drag one into a Mail draft (it leaves the tray) and drag another to the desktop with ⌥ (it stays). A browser image dropped on the notch also works.

---

## 4. Phase 3: Lyrics engine (week 3)

- [ ] **LRCLIB client** (`https://lrclib.net/api`):
  1. `GET /api/get?track_name&artist_name&album_name&duration` (exact match).
  2. Fallback `GET /api/search?track_name&artist_name`, then `?q=`.
  3. **Score** candidates: synced > plain > instrumental, duration delta (±2 s best, more than 20 s heavily penalized), and title equality. Clean titles first by stripping `(Remastered…)`, `- Live`, `feat.`, `(Official Video)`, `- Topic`, `VEVO`.
  4. Set a descriptive `User-Agent` (LRCLIB asks for one). Cache per (title, artist, duration) on disk. Prefetch the next track when it is known.
- [ ] **LRC parser**: multiple `[mm:ss.xx]` tags per line, `[offset:]`, and **enhanced LRC `<mm:ss.xx>` word tags**.
- [ ] **Word timing (key to the "word by word" feel)**: most LRCLIB entries are line-synced only. When word tags are missing, synthesize word times by spreading the line duration across words weighted by character/syllable count, with a short tail before the next line. Expose `WordTimer.progress(lineIndex, wordIndex, now) → 0…1`.
- [ ] Instrumental gaps: show a "• • •" breathing indicator when the gap is over ~5 s.
- [ ] "No lyrics for this song" state.
- [ ] Global offset setting (±0.5 s nudge).

---

## 5. Phase 4: Lock screen (weeks 4–5), the hardest part

- [ ] `LockMonitor`: distributed notifications + `CGSessionCopyCurrentDictionary` polling as a fallback. Also handle display sleep/wake and fast-user-switch.
- [ ] `SkyLightBridge`: `dlopen`/`dlsym` the 5 SLS functions listed in §0. Every symbol is optional; if any is missing, log it and disable the lock surface.
- [ ] `LockWindow`, one per display: full-screen, transparent, level 2010, `canBecomeVisibleWithoutLogin`, added to the level-400 space. Create it on lock and tear it down on unlock (Needle 1.0.4 fixed a quit-on-lock crash, so be careful with window lifetimes during lock/unlock).
- [ ] **Glass on the lock screen**: behind-window blur may not sample the lock-screen wallpaper, because it is a different process's layer. Practical approach: read the current wallpaper (`NSWorkspace.shared.desktopImageURL(for:)`), or your own live wallpaper frame, blur and refract it yourself in a Metal shader under the glass card, aligned to screen coordinates. needlex uses ScreenCaptureKit for this; prefer the wallpaper approach to avoid the Screen Recording permission.
- [ ] Layout (macOS lock-screen style): big clock (7 faces, selectable typeface, optional glass text) and a glass player card under the clock (art, title, artist, progress, prev/play/next).
- [ ] Interaction: click-through everywhere except the card's hit rects. Toggle `ignoresMouseEvents` from a ~40 ms cursor-position loop. Fade the overlay out when the user starts typing or moves to the password field.
- [ ] **Big cover mode**: click the art → it scales up with `matchedGeometryEffect` to fill the screen, and the background becomes the aura gradient from the palette.
- [ ] **Lock lyrics mode**: click again → full-screen lyrics using the selected style (Phase 5).
- [ ] Keep awake while lyrics play: an `IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep)` assertion, released on pause.
- [ ] Test on macOS 14, 15 and 26, and with multiple displays.

---

## 6. Phase 5: Lyric styles (weeks 5–7)

Each style is a SwiftUI view driven by `TimelineView(.animation)` that reads `WordTimer`. Shared knobs are the background (black / white / cover / aura / live wallpaper), the color source (album / custom) and the font.

| Style | Implementation sketch |
|---|---|
| **Lines** | Apple Music style. A vertical list with the active line centered. Past and future lines are dimmed and slightly blurred by distance. Per-word fill uses a gradient mask whose stop is `wordProgress`. A spring scroll on line change, with a slight scale-up of the active line and a small per-line stagger delay for the "glide". |
| **Big Words** | One (or a few) words at a time, huge and centered. Each word pops in with a scale+blur spring and is pushed out by the next. Emphasize long or stressed words with extra size. Optional: a picture for certain words (needlex does this). |
| **Lens** | The whole line is visible but blurred and low-opacity. The current word sharpens (blur → 0, scale 1.0 → 1.1, opacity → 1), like a focus pull, and the next word waits slightly out of focus. Use `.blur(radius:)` per word or a Metal `layerEffect` depth-of-field. |
| **Stars** | Each word is a star (a glowing point plus a label) placed by a deterministic layout per line. As each word is sung its star lights up and a line segment draws to the previous star, forming a constellation. Add a twinkling background starfield in `Canvas`. |
| **Terminal** | A monospace prompt (`> `). Characters type out at a rate fitted to word timings, with a blinking block cursor (needlex uses red). Previous lines scroll up like a log, with a CRT-ish green-on-black or album-colored option. |
| *(Aura, desktop)* | Cover in a soft glow with lyrics beside it; the active line is highlighted. |

- [ ] Shared renderer, so the same style works on the lock screen, desktop and in the island.
- [ ] Performance budget: at most 3 ms per frame at 120 Hz on M1. Profile with Instruments.

---

## 7. Phase 6: Desktop surfaces (dropped)

> **Dropped (2026-11-22):** built once, then removed by choice; not wanted for this project. Kept here for reference only.

- [ ] `DesktopWindow` per display at `CGWindowLevelForKey(.desktopWindow) + 1`, below desktop icons, `ignoresMouseEvents` except on controls, `[.canJoinAllSpaces, .stationary]`.
- [ ] **Turntable**: a vinyl `Canvas` with grooves, the cover as the label, rotation at 33⅓ rpm only while playing (ease in and out on play/pause), a tonearm, and the sleeve beside it.
- [ ] **Sleeve**: the record slides out of the cover on play, back in on pause, with the title and progress underneath.
- [ ] **Aura**: the whole desktop takes the album palette as a slow-moving mesh gradient (`MeshGradient` on macOS 15+), with the cover, player and lyrics beside it.
- [ ] Desktop lyrics: any style can render here.

---

## 8. Phase 7: Audio reactivity, Beat Glow and live wallpapers (dropped)

> **Dropped (2026-11-22):** built with a Core Audio process tap, then removed by choice. Capturing system audio makes macOS show the recording indicator, which isn't acceptable here. The island's equalizer stays a visual-only bounce. Kept here for reference only.

- [ ] **System audio tap**: Core Audio process taps (`AudioHardwareCreateProcessTap`, **macOS 14.2+**), with a "System Audio Recording" permission prompt. Feed an FFT (Accelerate/vDSP) → bass/mid/high energy + onset/beat detector → `AudioReactivity` stream. Don't store anything (Needle's privacy promise).
- [ ] **Beat Glow Rim**: a Metal shader drawing an animated gradient line around the screen edge (follow the rounded display corners). A wave travels on each beat. Render on the desktop and in the lock window.
- [ ] **Live wallpapers** (12 scenes in Needle; start with 3): neon sea (waves rise on bass), glass bust (refraction pulses), vortex fall, school of fish (boids that dart on onsets). Metal or SpriteKit. Scenes keep a calm idle motion when nothing plays, and can be the lyrics background and the lock-screen background.

---

## 9. Phase 8: Settings, polish and distribution (weeks 10–11)

- [ ] Searchable settings window (sidebar: General, Island, Lock Screen, Lyrics, Desktop, Wallpapers, Beat Glow) with big visual choice tiles and live previews.
- [ ] Onboarding "grown out of the notch": the island expands into a welcome card and walks through the permissions (Automation, Audio, Location, Calendar).
- [ ] Launch at login (`SMAppService.mainApp`).
- [ ] Multi-display: choose the screen for the island, the desktop surfaces and Beat Glow.
- [ ] Sparkle updates, a "What's New" view in the island after an update, and a Check for Updates button.
- [ ] Developer ID signing + `notarytool` + DMG.
- [ ] Optional later: listening diary (SwiftData, local only) and a weekly recap.

### Explicitly out of scope / caution
- **Face Unlock**: Needle stores the Mac password in Keychain and injects it. That is a security-sensitive design and should only be considered after everything else.
- **Typing mascot/keyboard sounds**: needs Input Monitoring. Low priority.
- **Don't reuse Needle's name, icon, paintings, wallpapers or the "Michael" mascot.** Build the behavior with your own branding and assets. Neither reference repo has a license, so learn from them without copying code.

---

## 10. Milestones

**Status (2026-11-22):**
- ✅ M1 (Spotify + Music via AppleScript)
- ✅ M3 (LRCLIB lyrics engine: scored matching, cache, estimated word timing)
- ✅ M4 (glass player on the lock screen)
- ✅ M5 (big cover → Lines lyrics on the lock screen, with keep-awake and tap-to-seek)
- ✅ M2 (notch island: opens on hover, cover-colour background, floating pill on Macs without a notch)
- ✅ M2b (file tray: drag a file near the notch to drop it, drag it back out; references or ⌘ copies, 24 h expiry)
- ✅ M6 (all 5 lyric styles on the lock screen: Lines, Big Words, Lens, Stars, Terminal; switch with the pill or the menu bar, choice saved)
- ✅ Island polish: Liquid Glass style with a rim lit in the cover's colours (or Black), and the island follows display changes and wake without a restart
- ✅ Island extras: pages (Player · Weather · Calendar · Controls) by tab or two-finger swipe; Open-Meteo weather (now + 6 h); calendar with an 11-day browser; volume/brightness sliders and mute; AirPods pop-down with L/R/case battery
- ✅ Any player: system Now Playing (Spotify, Music, browsers incl. YouTube Music, Amazon Music, …) via a small MediaRemote helper loaded into Apple-signed `/usr/bin/perl` (Helper/MediaRemoteHelper.m); falls back to AppleScript for Spotify/Music if the helper is unavailable
- ✅ Settings window (General · Island · Lock Screen · About), welcome tour that grows out of the notch, open at login (SMAppService), card-position preview, tray lifetime; `./build.sh install` puts the app in /Applications
- Builds are signed with the Apple Development identity so macOS keeps permissions across rebuilds.
- Click order on the lock screen: card → cover → lyrics. Typing the password returns to the card; media keys and clicks don't.

| # | Milestone | Proof |
|---|---|---|
| M1 | Now playing works | Debug window tracks Spotify and Music in real time |
| M2 | Island MVP | Hover peek, click open, controls, bounce, floating oval fallback |
| M2b | File tray | Drag a file near the notch, it opens and holds it, then drag it back out to any app |
| M3 | Lyrics engine | Correct LRCLIB match on 20 test songs, word timer stays in sync while seeking |
| M4 | **Lock screen MVP** | Glass player under the clock, with working play/pause/skip while locked |
| M5 | Lock lyrics | Big cover → full-screen Lines style on the lock screen |
| M6 | All 5 styles | Lines, Big Words, Lens, Stars and Terminal on lock and desktop |
| M7 | ~~Beat Glow~~ | Dropped (needs system audio capture) |
| M8 | ~~Live wallpapers~~ | Dropped (desktop and audio features are out of scope) |
| M9 | Ship | Notarized DMG, settings, updates, onboarding |

**Suggested first spike (1–2 days), before anything else:** prove the riskiest piece by getting a plain red SwiftUI window visible and clickable on the lock screen of your macOS version via the SkyLight space trick. If that works, everything else is ordinary app work.
