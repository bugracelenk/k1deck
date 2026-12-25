# K1Deck: design

Date: 2026-12-25. Status: approved by the user on 2026-12-25, with the knob and page changes below included.

Items marked **(my call)** were chosen during the design, not requested by the user. They are open to correction.

## Intent

The user has a MiraBox K1 Pro US keyboard with 6 LCD keys and 3 knobs. The vendor app, StreamDock, stays open only to drive those keys. It runs 12 processes (Chromium 109 and 5 Node plugins), uses about 640 MB of memory and 1.35 GB of disk, and averages 2.3% CPU in its main process.

K1Deck replaces it with one small native macOS menu bar app. The user mostly opens apps and controls media with these keys.

## Goals

- The 6 keys and 3 knobs work without StreamDock running.
- The user's two scenes, `Scenes 1` and `Music Console`, are there on first launch with their current icons.
- A translucent menu bar panel edits everything: scenes, pages, key actions and key icons.
- Targets **(my call)**, measured with the panel closed and animated icons playing: one process, under 60 MB memory footprint, under 6% of one CPU core on average. When nothing animates: under 1%. The first draft aimed for 1% while animating; the hardware test showed 5.5% at 30 frames per second, and the user chose constant, smooth animation.

## Non-goals

- Live widgets (clock, weather, calendar, to-do), OBS, Premiere and the StreamDock plugin system.
- Other MiraBox devices, other operating systems, more than one keyboard at a time.
- Keyboard RGB backlight, key remapping and firmware updates.
- Changing or deleting any StreamDock file.

## Anti-goals

- An embedded browser or a helper process.
- Losing the animated icons without telling the user.
- Leaving normal typing on the keyboard altered.

## Approaches considered

| Approach | Trade-off |
|---|---|
| **A. Native Swift app (picked)** | Lightest, and exactly the needed features. All UI must be written. |
| B. OpenDeck with the `opendeck-k1pro` plugin | Has a settings window already. The plugin targets Linux and needs porting; heavier than A. |
| C. Remove StreamDock's plugins | Least work. Saves about 105 MB of 640 MB, and Chromium stays. |

The user picked A, then asked for a settings panel in the style of the CleanMyMac menu bar panel.

## What the user decided

- Native Swift app.
- Settings live in a menu bar panel with a transparent background, like the CleanMyMac reference: rounded translucent panel, card tiles, small footer.
- A scene selector chooses which scene to edit. Scenes can be added and deleted.
- A scene can have more than one page. Pages can be added and removed.
- Knob 1 changes the scene, knob 2 changes the page within that scene, knob 3 adjusts the volume.
- Each key's action and icon can be changed.
- An "open app" key uses the app's own icon unless the user chooses an image.
- The two unused keys in `Music Console` stay blank.

## The panel

```
+--------------------------------------------+
|  Scenes 1  v              [+]  [rename] [x] |
|  K1 Pro connected                           |
|                                             |
|  +----------+ +----------+ +----------+     |
|  | WhatsApp | | Spotify  | | iTerm    |     |
|  +----------+ +----------+ +----------+     |
|  +----------+ +----------+ +----------+     |
|  | Telegram | | Chrome   | | Docker   |     |
|  +----------+ +----------+ +----------+     |
|                                             |
|  Page  < 1 of 2 >              [+] [remove] |
|                                             |
|  Key 1                                      |
|  Does    [ Open app        v ]              |
|  App     [ WhatsApp        v ]              |
|  Icon    (img)  [Choose...] [Use app icon]  |
|                                             |
|  Brightness  ----o--------------  25%       |
|  [x] Start at login                 [Quit]  |
+--------------------------------------------+
```

- The tiles match the physical key layout and show each key's icon. Clicking a tile opens its editor below the grid.
- Edits save and appear on the keyboard immediately. There is no Save button **(my call)**.
- Selecting a scene in the panel also shows it on the keyboard, so edits are visible. The same applies to selecting a page. Turning the scene or page knob updates an open panel **(my call)**.
- Deleting a scene asks for confirmation inside the panel. The last scene cannot be deleted. A new scene starts with one page of 6 blank keys **(my call)**.
- A new page is added after the current one, with 6 blank keys, and is shown. Removing a page asks for confirmation inside the panel. The last page of a scene cannot be removed **(my call)**.
- The panel stays open while a file picker is in use, and otherwise closes on an outside click.
- The panel uses the system translucent material and follows light and dark mode **(my call)**. When Reduce Transparency is on, it uses a solid background. All controls have accessibility labels.
- UI text is in English **(my call)**.

## Key actions

| Action | Setting | Default icon |
|---|---|---|
| Nothing | none | black key |
| Open app | an app chosen from installed apps, or any `.app` file | the app's icon |
| Media | play/pause, next, previous, mute, volume up, volume down | a system symbol |
| Open website | an `http` or `https` address | a system symbol |
| Hotkey | one recorded key combination | the combination as text |

Website and hotkey are included because the user's other StreamDock scenes use them **(my call)**. K1Deck never runs shell commands.

Actions run on key press. Opening an app that is already running brings it to the front. If an app is missing, the key does nothing and its tile shows a warning.

Media and volume actions send the standard macOS media keys, so they control whichever player is active and show the normal volume display.

## Knobs

The same in every scene, and not editable in this version:

| Knob | Turn | Press |
|---|---|---|
| 1 | previous / next scene, wrapping around | nothing |
| 2 | previous / next page in the current scene, wrapping around | nothing |
| 3 | volume down / up | mute **(my call)** |

With only one page, knob 2 does nothing. Each scene remembers the page it last showed **(my call)**. The hardware test records which physical knob sends which code, numbered as the user described them.

## Icons

- Accepted images: PNG, JPEG, HEIC and GIF. A chosen image is copied into K1Deck's own folder, so deleting the original does not break the key.
- Images are center-cropped to a square and converted to 64x64 JPEG, rotated as the device requires.
- GIFs play at their original speed, up to 30 frames per second. The user saw 20 and 12 as choppy, so the rate is not reduced to save CPU. Frames that did not change are not sent again. Each frame is compressed to fit in two data packets **(my call)**. Frames are converted once and stored in a disk cache; playback only reads and sends them.
- Only the visible page animates. Animation pauses while the display is asleep or the session is locked.

## Device protocol

Confirmed on this Mac, from the USB registry and StreamDock's log:

- USB `5548:1025`, firmware `V3.010.03.021`, high-speed link (480 Mbit/s).
- Vendor collection: usage page `0xFFA0`, usage `1`, report ID `0x04`, 1024 data bytes out, 512 in.

From public sources, corrected by the hardware test in `docs/hardware-notes.md`:

- A command is report ID, `CRT`, two zero bytes, the command name, then its parameters directly after the name, zero-padded to 1024 bytes.
- Commands used: `DIS` wake, `LIG` brightness, `CLE` clear, `BAT` image header, `STP` apply, `CONNECT` keep-alive.
- An image is a `BAT` header with a big-endian 32-bit length and the key number, then JPEG data with 1023 bytes per report, then `STP`. The keyboard drops the last byte of a full report.
- The SDK sends `CONNECT` every 10 seconds.
- Input reports begin with `ACK`. Counting the report ID as byte 0, the event code is at byte 10 and the state at byte 11.
- Key codes: top row `05 03 01`, bottom row `06 04 02`. Knob press: `25 30 31`. Knob turn (left/right): `50/51`, `60/61`, `90/91`.

Image slots use the same numbers as the key codes.

Sources: [MiraBox SDK](https://github.com/MiraboxSpace/StreamDock-Device-SDK) (MIT), [keydeck protocol notes](https://github.com/teras/keydeck/blob/main/driver/PROTOCOL.md). `opendeck-k1pro` is GPL-3.0: use it for facts only and copy no code.

## Hardware test comes first

Before any app code, a throwaway command-line program checks the protocol with StreamDock closed. It must show:

1. The vendor interface opens, and which macOS permission that needs.
2. A different test image lands on each of the 6 keys, upright.
3. Every key and knob produces the expected code.
4. Six animated keys play smoothly, with the CPU cost recorded at the original speed, 20 and 12 frames per second.
5. Normal typing works throughout, and Command and Option keep their positions. If the keyboard loses its Mac layout after being replugged without StreamDock, K1Deck must send the Mac-mode command (`CPOS`, `M`) when it connects.
6. The keyboard recovers after the program exits and after a replug.

If 1, 2 or 3 fails, stop and report. The remaining work depends on them.

## App structure

One Swift package, no third-party dependencies, macOS 27, Apple silicon.

| Part | Responsibility |
|---|---|
| Device | Finds the keyboard, connects and reconnects, sends images and commands, reports key and knob events. Knows nothing about scenes. |
| Store | Loads, checks and saves scenes and settings. |
| Icons | Turns an app icon, image, GIF or symbol into device frames, with the disk cache. |
| Actions | Runs one action. |
| Controller | Holds the current scene and page and connects the other parts. |
| Panel | The SwiftUI interface. Its views are released when it closes. |

Data lives in `~/Library/Application Support/K1Deck/`: `config.json` with a version number, and `icons/`. Derived frames go in `~/Library/Caches/K1Deck/`. Writes are atomic. An unreadable config is renamed and kept, the app starts with defaults, and the panel says so.

## First-launch import

If K1Deck has no config, it reads StreamDock's `Scenes 1` and `Music Console` and copies their icons. StreamDock's files are only read. If they are missing, K1Deck starts with one scene that has one blank page.

Each imported scene has one page, as in StreamDock today. The grid below is what the import must produce. Imported GIFs count as chosen images, so "Use app icon" can replace them.

| Scene | Top row | Bottom row |
|---|---|---|
| Scenes 1 | WhatsApp, Spotify, iTerm | Telegram, Chrome, Docker |
| Music Console | Next, Mute, Play/Pause | blank, Previous, blank |

The user's other K1 Pro scenes (Keyboard, Word, Touchbar, Info. Board, GIF Wallpaper, Favorite Web) are not imported **(my call)**. They stay in StreamDock's files.

StreamDock stores a key as `column,row`, and `appId` is a zero-based index into that key's `applications` list.

## Problems the app must handle

| Situation | Behavior |
|---|---|
| Keyboard unplugged | The panel shows "Not connected". Reconnects and redraws automatically. |
| Mac sleeps and wakes | Reconnects if needed and redraws the current page. |
| StreamDock is running | K1Deck does not touch the keyboard. The panel explains why and offers a "Quit StreamDock" button. |
| A permission is missing | The panel names it, says what it is for and links to the right System Settings page. Opening apps still works without Accessibility. |
| Quit | Releases the keyboard cleanly so its built-in behavior returns. |

Expected permissions: Input Monitoring to open the keyboard, and Accessibility to send media keys and hotkeys. K1Deck discards ordinary typing reports without storing or logging them. It makes no network connections.

## Install and going back

- The build script produces `K1Deck.app`, signed with the Apple Development certificate already on this Mac, so macOS keeps the permissions between builds. It is copied to `/Applications`.
- "Start at login" uses the standard macOS login item service. It is off until the user turns it on.
- StreamDock starts at login through a LaunchAgent, `com.StreamDock.plist`. Turning that off is a separate step that needs the user's explicit yes, after K1Deck is working.
- To go back: quit K1Deck and open StreamDock.

## Testing

- Automated: command and image packet bytes, input decoding, config load/save/corruption, import from a trimmed copy of the real StreamDock files, GIF frame timing, scene add/delete/rename rules, page add/remove rules, and scene and page wrap-around.
- On the keyboard, with the user: every key and knob, both scenes, adding and removing a page, editing an action and an icon, unplug/replug, sleep/wake, quit.
- Measured: memory and CPU over 10 minutes with `Scenes 1` animating, compared with the targets above.

## Left to the builder

Visual details inside the described panel, internal type names, cache format, the clean-release command, and the exact order of start-up commands, guided by the hardware test.
