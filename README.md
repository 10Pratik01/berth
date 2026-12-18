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

- **As many docks as you like.** Fix each one to an edge or float it anywhere. Horizontal or vertical, with its own size, spacing, colour, blur, border and opacity.
- **Magnification.** Icons grow under the pointer like the macOS Dock, with an adjustable size.
- **Always fits.** A dock with more items than fit on its screen shrinks its icons, and grows them back when there's room.
- **Every screen.** Pick the display for each dock. Berth recognises your monitors when they are plugged back in, even two of the same model.
- **Hiding.** Auto-hide at the screen edge, collapse, hide in full screen, or show a dock with a global keyboard shortcut.
- **Live app info.** Running-app dots, notification badges and window previews with close, minimise and zoom buttons.
- **Focus filters.** Show or hide docks when a Focus mode turns on.
- **Profiles.** Save which docks are showing as "Work", "Home" or "Presenting", and switch from the menu bar or with a shortcut.
- **Docks for each desktop.** Limit a dock to chosen desktops (Spaces), such as a coding dock on desktop 2 only.
- **Per-app docks.** A dock can appear only while chosen apps are in front, like a design dock for Figma.
- **Keep windows clear.** Optionally nudge large windows so they don't sit under a fixed dock, and hide the macOS Dock (your own Dock settings come back when you turn it off or quit).
- **Light on your Mac.** Berth waits for macOS to report changes instead of checking constantly. It uses close to 0% CPU when you're not interacting with it.

### Widgets

Right-click a dock to add one.

| Widget | What it does |
|---|---|
| Clock | Time and date. Click to open Calendar if you like. |
| Finder, Trash | Open them, see how many files are in the Trash, put files back or empty it. |
| Folder stack | Browse a folder in a pop-up without opening Finder. |
| File shelf | Park files for later, as references or copies. |
| Website | A shortcut to any web address. |
| Live macOS Dock | Mirrors your running apps or the whole macOS Dock. |
| Apps in this Space | Only the apps with windows on the current desktop. |
| Public IP, Stripe balance | Small text widgets that refresh on a timer. |
| App group | Opens a set of apps with one click, and can hide everything else. Right-click to quit them all. |
| Now playing | The song playing in Music, Spotify or YouTube Music in a browser. Click to play or pause; right-click for next and previous. Optionally also shows every other app playing sound, such as your browser. |
| System stats | Processor, memory, battery, network speed or free disk space, updated only while on screen. |
| Camera & mic | Turns green while a camera is on and orange while apps record from a microphone, with their icons. |
| Clipboard history | Your recent copies, text and files. Click one to copy it again. Kept in memory only; passwords are never kept. |
| Weather | Current conditions and a 4-day forecast for a city you choose. |
| Virtual pet | A cat that walks, naps and wants feeding. |
| Spacer, divider | Group your items. |

Docks can also have falling snow or fireworks.

## Screenshots

| Dock settings | First launch |
|---|---|
| ![Dock settings with the list of items](docs/images/settings-dock.png) | ![Welcome window](docs/images/welcome.png) |

![A Berth dock with apps, a clock, a pet, a folder stack and the Trash](docs/images/dock.png)

## Install

1. Download **Berth.zip** from the [latest release](../../releases/latest) and open it.
2. Drag **Berth.app** into **Applications** and open it.
3. If macOS says it can't check Berth for malicious software, go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once.

Berth is signed ad hoc and isn't notarised by Apple yet, which is why step 3 is needed.

## Permissions

All of them are optional. Berth asks for each one only when you turn on a feature that needs it.

| Permission | Used for |
|---|---|
| Accessibility | Badges, window controls, the Live macOS Dock widget, keeping windows clear |
| Screen Recording | Pictures in window previews. Nothing is saved or sent anywhere. |
| Full Disk Access | Listing and counting what's in the Trash |
| Automation (Finder) | Emptying the Trash |
| Automation (Music, Spotify, browsers) | Play, pause and skip from the Now playing widget, and reading YouTube Music tabs |

Berth only goes online for the Weather widget (open-meteo.com, which receives only your chosen city's coordinates), the Public IP widget (api.ipify.org), the Stripe widget (api.stripe.com, with a restricted read-only key kept in your Keychain) and when you download a custom icon.

## Build from source

Built with Xcode 26. Xcode 16 or later should work but has not been tested.

```sh
git clone <this repository>
cd berth
open Berth.xcodeproj            # then press Run
```

Or from the terminal:

```sh
xcodebuild -project Berth.xcodeproj -scheme Berth test   # run the tests
scripts/release.sh 1.0.0                                 # build dist/Berth.app and dist/Berth.zip
```

The project is signed ad hoc, so macOS may ask for permissions again after each rebuild. Pick your own team under **Signing & Capabilities** to avoid that.

Settings live in `~/Library/Application Support/Berth/state.json`, with a backup next to it. Set `BERTH_HOME` to use a different folder while testing.

### Project layout

| Folder | Contents |
|---|---|
| `Berth/Model` | Saved data and logic with no interface. `BerthTests` covers this. |
| `Berth/Dock` | Dock windows, icons, dragging and pop-ups. `DockController` owns the state. |
| `Berth/Placement` | Screens, shortcuts, hiding the macOS Dock, Focus filters |
| `Berth/Live` | Running apps, badges, window previews |
| `Berth/Widgets` | The widgets and their animations |
| `Berth/Settings` | The settings windows |
| `docs` | The project website (GitHub Pages) and the images in this README |
| `scripts` | `release.sh` builds a release |

## Releasing

Pushing a version tag builds, tests and publishes a release automatically (`.github/workflows/release.yml`):

```sh
git tag v1.0.0
git push origin v1.0.0
```

GitHub then lists **Berth.zip** under the release, along with the source code as `.zip` and `.tar.gz`. To publish from your own Mac instead, run `scripts/release.sh 1.0.0 --publish` (needs the [GitHub CLI](https://cli.github.com), logged in with `gh auth login`).

## Known limits

- Badges appear only for apps that are in the macOS Dock.
- macOS says when a camera is in use but not which app is using it.
- Clipboard history keeps text and files, not images.
- Now playing shows song names for Music, Spotify and YouTube Music only. Browsers and other apps appear as "playing sound" without a title (macOS 14.2 or later).
- macOS doesn't say which Space a minimised window is in, so minimised apps appear in every Space.
