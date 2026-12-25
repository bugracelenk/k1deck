# K1Deck

A small, native macOS menu bar app for the six LCD keys and three knobs of the MiraBox K1 Pro keyboard. It replaces the vendor's app, StreamDock.

## Why

I use the LCD keys mostly to open apps and control music. For that, StreamDock had to stay open all day, and it used far more resources than the job needs: it ships a whole browser engine and several plugin processes. So I worked out how the keyboard talks to the Mac and wrote a small app that does only what I use.

Measured on my Mac:

| | StreamDock | K1Deck |
|---|---|---|
| Processes | 12 | 1 |
| Memory | about 640 MB | 25 to 35 MB |
| App size | 1.0 GB | 1.6 MB |
| CPU, share of one core | 2.3% on average, main process only | 0.6% with nothing animated, 4.3 to 5.2% with six icons animated at 30 fps |

The CPU numbers are not a like-for-like comparison. Smooth animation is K1Deck's main cost, because every frame is sent to the keyboard over USB.

## What it does

**Keys.** Each key can:

- open an app
- send a media key: play/pause, next, previous, mute, volume up or down
- open a website
- send a hotkey

**Icons.** A key shows the app's own icon, a symbol, or your own PNG, JPEG, HEIC or GIF. GIFs are animated at up to 30 frames per second.

**Scenes and pages.** A scene is a set of keys for one purpose, and it can have several pages.

**Knobs.**

| Knob | Turn | Press |
|---|---|---|
| 1 | change the scene | |
| 2 | change the page | |
| 3 | change the volume | mute |

**Settings.** Click the menu bar icon for a translucent panel, where you can edit scenes, pages, keys, icons and brightness, and turn on "Start at login".

**Import.** On its first start, K1Deck copies the scenes named `Scenes 1` and `Music Console` from StreamDock, with their icons. It only reads StreamDock's files.

**Private.** Ordinary typing is ignored, never stored or logged. The app makes no network connections and has no third-party dependencies.

## Requirements

- MiraBox K1 Pro, USB ID `5548:1025`. Tested with the K1 Pro US, firmware `V3.010.03.021`. Other models are not supported.
- macOS 27 on Apple silicon
- Xcode or its command line tools with Swift 6.4, to build it

## Build and install

```sh
swift test
scripts/build-app.sh
```

This makes `build/K1Deck.app`. Quit K1Deck if it is running, copy the app to `/Applications` and open it.

The script signs with the first Apple Development certificate in the keychain. macOS may show a keychain dialog for it. To sign without a certificate:

```sh
SIGN_IDENTITY=- scripts/build-app.sh
```

## Permissions

In System Settings, under Privacy & Security, allow:

- **Input Monitoring**, to use the keyboard's LCD keys and knobs
- **Accessibility**, to send media keys and hotkeys

Without a certificate, macOS ties the permissions to one exact build. After you install another one, the switches still look on but do nothing. Clear the old entries, open K1Deck and allow both again:

```sh
tccutil reset ListenEvent com.k1deck.app
tccutil reset Accessibility com.k1deck.app
```

## StreamDock

Only one app can use the keyboard at a time. While StreamDock runs, K1Deck leaves the keyboard to it. To go back to StreamDock, quit K1Deck and open StreamDock.

## Files

- Settings and icons: `~/Library/Application Support/K1Deck`
- Rendered icons, safe to delete: `~/Library/Caches/K1Deck`

## How it works

The keyboard has a separate USB HID interface for its keys and knobs. K1Deck sends it 64x64 JPEG images and receives key and knob events. The details are in the [hardware notes](docs/hardware-notes.md) and the [design](docs/superpowers/specs/2026-12-25-k1deck-design.md).

The protocol comes from tests on my own keyboard and two public sources: the [MiraBox SDK](https://github.com/MiraboxSpace/StreamDock-Device-SDK) and the [keydeck protocol notes](https://github.com/teras/keydeck/blob/main/driver/PROTOCOL.md).

K1Deck is not affiliated with MiraBox.

## License

[MIT](LICENSE)
