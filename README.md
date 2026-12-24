<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Berth icon">
</p>

<h1 align="center">Berth</h1>

<p align="center">
  Extra docks for macOS. Put apps, files, folders, websites and widgets on any edge of any screen.<br>
  Native Swift · macOS 14 or later · Apple silicon and Intel · no accounts, no licence keys
</p>

<p align="center">
  <a href="../../releases/latest/download/Berth.zip"><b>Download the latest version</b></a> ·
  <a href="../../releases">All releases</a>
</p>

![A Mac desktop with a Berth dock along the bottom and a second dock on the right edge](docs/images/hero.png)

## Features

### Docks
- **As many docks as you like.** Fix each one to an edge or float it anywhere. Horizontal or vertical, with its own size, spacing, colour, blur or Liquid Glass background, border and opacity.
- **Magnification.** Icons grow under the pointer like the macOS Dock, easing in and out smoothly, and push their neighbours apart. Moving the pointer only redraws the icons, so it stays light (about 10–15% CPU while sweeping across a dock). Turn it on in a dock's **Look › Magnification** and choose how large icons grow (1.2× to 2.5×).
- **Always fits.** A dock with more items than fit on its screen shrinks its icons, and grows them back when there's room.
- **Every screen.** Pick the display for each dock. Berth recognises your monitors when they are plugged back in, even two of the same model.
- **Hiding.** Auto-hide like the macOS Dock: the dock slides off its screen edge (or fades, if you prefer) and comes back when the pointer reaches that edge. Turn it on or off from the dock's right-click menu. You can also collapse a dock, hide it in full screen, or show it with a global keyboard shortcut.

### The right dock at the right time
- **Profiles.** Save which docks are showing as "Work", "Home" or "Presenting", and switch from the menu bar or with a shortcut (**Manage Docks › Profiles**).
- **Docks for each desktop.** Limit a dock to chosen desktops (Spaces), such as a coding dock on desktop 2 only.
- **Per-app docks.** A dock can appear only while chosen apps are in front, like a design dock for Figma.
- **Focus filters.** Show or hide docks when a Focus mode turns on.

The last three are in each dock's **Behavior › Show only on** settings.

### Working with apps
- **Live app info.** Running-app dots, notification badges and window previews with close, minimise and zoom buttons.
- **Keep windows clear.** Turn off **Allow windows to overlap** on a fixed dock and windows you make large stay off that whole edge, clear of the tallest dock there. You can also hide the macOS Dock (your own Dock settings come back when you turn it off or quit).
- **Drop to pin.** Drop a document on a dock to pin its folder; apps and folders are pinned as they are.

### Light on your Mac
Berth waits for macOS to report changes instead of checking constantly, and stops all work for docks you can't see. It uses close to 0% CPU when you're not interacting with it.

| Setup | Idle CPU |
|---|---|
| Docks with apps, folders, clock, pet | 0.00–0.02% |
| Magnification on, mouse moving elsewhere | 0.00% |
| Camera & mic, clipboard history, weather | 0.00–0.02% each |
| Five system-stats rings updating every 2 s | about 0.3% |

## Widgets

Right-click a dock › **Add Widget**. Right-click a widget › **Customize…** for its settings.

| Widget | What it does |
|---|---|
| Clock | Time and date in any time zone. Click to open Calendar if you like. |
| Finder, Trash | Open them, see how many files are in the Trash, put files back or empty it. |
| Folder stack | Browse a folder in a pop-up without opening Finder. |
| File shelf | Park files for later, as references or copies. |
| Website | A shortcut to any web address, with the site's own icon if you like. |
| App group | Opens a set of apps with one click, and can hide everything else. Right-click to quit them all. |
| Now playing | The song playing in Music, Spotify or YouTube Music in a browser. Click to play or pause; right-click for next and previous. Can also show every other app playing sound. |
| System stats | Processor, memory, battery, network speed or free disk space, read only while on screen. |
| Camera & mic | Turns green while a camera is on and orange while apps record from a microphone, with their icons. |
| Clipboard history | Your recent copies, text and files, with search. Click one to copy it again. |
| Weather | Current conditions and a 4-day forecast for a city you choose. |
| Live macOS Dock | Mirrors your running apps or the whole macOS Dock. |
| Apps in this Space | Only the apps with windows on the current desktop. |
| Public IP, Stripe balance | Small text widgets that refresh on a timer. |
| Virtual pet | A cat that walks, naps and wants feeding. |
| Spacer, divider | Group your items. |

Docks can also have falling snow or fireworks.

### YouTube Music

Now playing finds YouTube Music in **Chrome, Brave, Edge, Vivaldi** and **Safari**. For the song, artist and working buttons, allow JavaScript from Apple Events once:

- **Chrome, Brave, Edge, Vivaldi:** View › Developer › Allow JavaScript from Apple Events
- **Safari:** Settings › Advanced › Show features for web developers, then Develop › Allow JavaScript from Apple Events

Without it, Berth shows the tab's title and uses the media keys, which need Accessibility. The tab is checked every 5 seconds, and only while the browser is playing sound.

## Screenshots

| Dock settings | First launch |
|---|---|
| ![Dock settings with the list of items](docs/images/settings-dock.png) | ![Welcome window](docs/images/welcome.png) |

![A Berth dock with apps, a clock, a pet, a folder stack and the Trash](docs/images/dock.png)

## Install

1. Download **Berth.zip** from the [latest release](../../releases/latest) and open it.
2. Drag **Berth.app** into **Applications** and open it.
3. If macOS says it can't check Berth for malicious software, go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

Berth is signed ad hoc and isn't notarised by Apple yet, which is why step 3 is needed. To update, choose **Check for Updates…** from Berth's menu (or **Settings › General › Updates**), then **Install and Reopen**. Berth downloads the new Berth.zip from this repository's releases, checks that it's an intact Berth of that version, replaces itself and reopens. Your docks and settings carry over. Berth must be in a folder you can write to, such as **Applications**.

## Privacy and permissions

Every permission is optional. Berth asks for each one only when you turn on a feature that needs it.

| Permission | Used for |
|---|---|
| Accessibility | Badges, window controls, the Live macOS Dock widget, keeping windows clear, media keys |
| Screen Recording | Pictures in window previews. Nothing is saved or sent anywhere. |
| Full Disk Access | Listing and counting what's in the Trash |
| Automation (Finder) | Emptying the Trash |
| Automation (Music, Spotify, browsers) | Play, pause and skip in Now playing, and reading YouTube Music tabs |

No camera, microphone or location permission is needed: the Camera & mic widget only reads whether they're in use, and Weather uses a city you type.

**What leaves your Mac.** Berth only goes online for:
- the Weather widget: [Open-Meteo](https://open-meteo.com), which receives only your chosen city's coordinates;
- the Public IP widget: api.ipify.org;
- the Stripe widget: api.stripe.com, with a restricted read-only key kept in your Keychain;
- downloading a website's icon when you ask for it;
- checking for updates, only when you ask: api.github.com and this repository's release download.

**What stays.** Clipboard history is kept in memory only and is gone when Berth quits. Anything a password manager marks as private is never kept. Your docks and settings are stored in one file on your Mac (see below).

## Build from source

Built with Xcode 26. Xcode 16 or later should work but has not been tested.

```sh
git clone <this repository>
cd berth
open Berth.xcodeproj            # then press Run
```

Or from the terminal:

```sh
xcodebuild -project Berth.xcodeproj -scheme Berth test   # run the 30 tests
scripts/release.sh 1.3.0                                 # test, then build dist/Berth.app and dist/Berth.zip
```

The project is signed ad hoc, so macOS may ask for permissions again after each rebuild. Pick your own team under **Signing & Capabilities** to avoid that.

Settings live in `~/Library/Application Support/Berth/state.json`, with a backup next to it. A file that can't be read is set aside, never overwritten. Set `BERTH_HOME` to use a different folder while testing.

### Configuration

The web services are listed under `BerthServices` in `Info.plist`, so you can point them elsewhere (for example a self-hosted Open-Meteo) without changing code:

| Key | Default |
|---|---|
| `Forecast` | `https://api.open-meteo.com/v1/forecast` |
| `PlaceSearch` | `https://geocoding-api.open-meteo.com/v1/search` |
| `PublicIP` | `https://api.ipify.org?format=json` |

The Stripe address is deliberately not configurable, so a Stripe key can only ever be sent to Stripe.

### Project layout

| Folder | Contents |
|---|---|
| `Berth/Model` | Saved data and logic with no interface: layout and magnification maths, profiles, parsing, the script safety rules. `BerthTests` covers this. |
| `Berth/Dock` | Dock windows, icons, dragging, magnification and pop-ups. `DockController` owns the state. |
| `Berth/Placement` | Shortcuts, hiding the macOS Dock, launch at login, Focus filters |
| `Berth/Live` | Information from macOS: running apps, badges, window previews, now playing, sound and microphone use, camera, clipboard, system stats |
| `Berth/Widgets` | The widgets, their pop-ups and animations |
| `Berth/Settings` | The settings windows |
| `docs` | The project website (GitHub Pages) and the images in this README |
| `scripts` | `release.sh` builds a release |

### Notes for contributors

- **AppleScript.** Now playing talks to Music, Spotify and browsers with AppleScript. Scripts can only be built by `ScriptSource` (`Berth/Model/Scripts.swift`), from fixed text and an app on a fixed list, so nothing from a song title or web page can become code. A test checks that anything else is refused.
- **Desktops.** macOS has no public way to tell which desktop is showing, so `Berth/Model/Spaces.swift` reads it from SkyLight, a private part of macOS that many dock and window apps use. If a macOS update removes it, desktop rules stop hiding docks and the settings say so; nothing else is affected.
- **Performance.** New features should keep idle CPU near 0%: prefer notifications from macOS to timers, and stop work while a dock is hidden.

## Releasing

Pushing a version tag builds, tests and publishes a release automatically (`.github/workflows/release.yml`):

```sh
git tag v1.3.0
git push origin v1.3.0
```

GitHub then lists **Berth.zip** under the release, along with the source code as `.zip` and `.tar.gz`. To publish from your own Mac instead, run `scripts/release.sh 1.3.0 --publish` (needs the [GitHub CLI](https://cli.github.com), logged in with `gh auth login`).

## Version history

| Version | Highlights |
|---|---|
| 1.5.0 | Smoother, lighter magnification that follows the pointer exactly; Liquid Glass background |
| 1.4.0 | Slide-away auto-hide, Hiding On/Off in the right-click menu, keep windows clear per dock, drop a file to pin its folder |
| 1.3.0 | Camera & mic, clipboard history and weather widgets |
| 1.2.1 | Magnification, docks that always fit on screen, YouTube Music |
| 1.2.0 | App groups, Now playing, system stats |
| 1.1.0 | Profiles, docks for each desktop, per-app docks |
| 1.0.0 | First release |

## Known limits

- Badges appear only for apps that are in the macOS Dock.
- macOS says when a camera is in use but not which app is using it. The microphone shows apps on macOS 14.2 or later.
- Clipboard history keeps text and files, not images.
- Now playing shows song names for Music, Spotify and YouTube Music only. Other apps appear as "playing sound" without a title (macOS 14.2 or later).
- macOS doesn't say which Space a minimised window is in, so minimised apps appear in every Space.
- While icons are magnified, clicks just above them go to the dock rather than the window behind.
