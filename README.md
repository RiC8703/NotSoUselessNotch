# NotSoUselessNotch

Turns the MacBook notch into something useful: a music island with live lyrics, a file tray, weather, your calendar and quick controls. When your Mac is locked, a glass Now Playing player shows on the lock screen.

It works with whatever you play, including Spotify, Apple Music, YouTube Music, Amazon Music and anything else that shows in Control Center.

## Features

### The island
- **Hover the notch** to open it, with no click needed. The closed notch grows a little to show the cover art and a live equalizer while music plays.
- **Player:** cover, title, progress bar with seeking, and play/pause, next and previous. In Black mode the background takes on the cover's colours; Liquid Glass is the other option.
- **Swipe with two fingers** for more pages:
  - **Weather:** the temperature now and for the next 6 hours.
  - **Calendar:** today's events, and you can browse 5 days back or ahead.
  - **Controls:** volume, mute and display brightness.
- **AirPods and headphones:** when they connect, a pop-down shows the battery for each bud and the case.
- **Full screen:** in a full-screen app the island shrinks back to the plain notch.
- **Macs without a notch** get a small floating island at the top of the screen.

### File tray
- Drag a file towards the notch to drop it into the tray, then drag it back out when you need it.
- Hold ⌘ while dropping to keep a copy instead of a link. Hold ⌥ while dragging out to leave the file in the tray.
- Also takes images, links and text. Files stay for a day by default (1 hour to 1 week in Settings).

### Lock screen
- A glass player card sits just above the password field when your Mac is locked.
- **Click the cover** for a full-screen big-cover view with a blurred backdrop.
- **Lyrics mode** shows synced, word-by-word lyrics in five styles: Lines, Big Words, Lens, Stars and Terminal.
- Typing your password always brings back the small card. Media keys and the player's buttons don't.

### Lyrics
- Synced lyrics come from [LRCLIB](https://lrclib.net). They're cached on your Mac, and the Lines style highlights each word as it's sung.

## Install

1. Download `NotSoUselessNotch-x.y.z.zip` from the [latest release](../../releases/latest) and unzip it.
2. Drag **NotSoUselessNotch.app** into your **Applications** folder.
3. Open it. macOS will say it can't verify the app, because it isn't notarized by Apple (that needs a paid developer account). Click **Done**, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.
4. The welcome tour grows out of the notch and walks you through the rest.

Settings live in the menu bar icon (◉).

**Requirements:** macOS 14 Sonoma or later, on Apple silicon or Intel. Liquid Glass needs macOS 26.

## Permissions

None are required. Music, lyrics, the lock screen and the tray work without any of them.

| Permission | What for | When it's asked |
|---|---|---|
| Location | Weather where you are, rounded to about 1 km before it's sent to Open-Meteo | Welcome tour or Settings |
| Calendars | Events on the Calendar page (read only) | Welcome tour or Settings |
| Files in Downloads, Desktop or Documents | Keeping files you drop in the tray | The first time you drop one from there |
| Automation (Spotify or Music) | Only if the system's Now Playing isn't available (see below) | When needed |

## How it works

A few parts rely on private macOS behaviour, so a macOS update could break them. Each one fails gracefully.

- **Any music player.** Since macOS 15.4, only Apple's own apps may read the system's Now Playing information. A tiny helper ([`Helper/MediaRemoteHelper.m`](Helper/MediaRemoteHelper.m)) runs inside Apple's `/usr/bin/perl`, which macOS trusts, and passes that information to the app. Open-source notch apps like boring.notch use the same trick. The helper only reads what's playing and sends play/pause, next, previous and seek. If it ever stops working, the app falls back to Spotify and Apple Music through AppleScript.
- **The lock screen.** The player window is placed in a private SkyLight "space" that sits above the lock screen. Typing is detected from the system idle timer, so the app never reads keystrokes.
- **Nothing leaves your Mac except:**
  - song title, artist and album to LRCLIB, to look up lyrics;
  - rounded coordinates to Open-Meteo, for weather.

## Build from source

You'll need Xcode (or its command line tools) with Swift 6.

```sh
git clone https://github.com/RiC8703/NotSoUselessNotch.git
cd NotSoUselessNotch
./build.sh install     # release build, copied to /Applications and launched
```

| Command | Does |
|---|---|
| `./build.sh` | Debug build, `NotSoUselessNotch.app` in the project folder |
| `./build.sh release` | Release build, same place |
| `./build.sh install` | Release build, installed to `/Applications` and relaunched |
| `./build.sh dist` | Universal (Apple silicon + Intel) build, zipped into `dist/` for sharing |

Builds are signed with your "Apple Development" certificate if you have one, so macOS remembers the app's permissions between builds. Otherwise they're ad-hoc signed. `dist` is always ad-hoc signed, unless you set `DIST_IDENTITY`.

The log is at `~/Library/Logs/NotSoUselessNotch.log` (Settings → About → Open Log).

### Project layout

```
Sources/NotSoUselessNotch/
  Island/        the notch island: geometry, shape, pages, hover and drop handling
  Tray/          file tray storage and drag in/out
  LockScreen/    lock-screen player, big cover, wallpaper glass
  Lyrics/        LRCLIB lookup, LRC parsing, the five lyric styles
  NowPlaying/    system Now Playing (helper) and AppleScript fallback
  Services/      weather and calendar
  System/        SkyLight bridge, lock and typing detection, audio and brightness, headphones
  Settings/      settings window
  Onboarding/    welcome tour
  Support/       settings storage, launch at login, permissions, shared views
Helper/          the Now Playing helper library
```

## Credits

- Inspired by [Needle](https://needlemac.com). This is an independent project with no connection to it.
- Lyrics: [LRCLIB](https://lrclib.net)
- Weather: [Open-Meteo](https://open-meteo.com)
