# K1Deck

A small macOS menu bar app for the MiraBox K1 Pro keyboard (USB `5548:1025`). It replaces StreamDock for the six LCD keys and the three knobs.

- **Keys:** open an app or a website, send a media key or a hotkey. Icons can be the app's own, PNG, JPEG, HEIC or animated GIF at up to 30 frames per second.
- **Knob 1:** changes the scene.
- **Knob 2:** changes the page in the scene.
- **Knob 3:** changes the volume. Pressing it mutes.
- **Settings:** click the menu bar icon.

On its first start K1Deck imports the scenes and icons from StreamDock. It only reads StreamDock's files.

## Build and install

Needs macOS 27 and Xcode's command line tools.

```sh
swift test
scripts/build-app.sh
```

The script signs with the first Apple Development certificate in the keychain. macOS may show a keychain dialog for it. To sign without a certificate:

```sh
SIGN_IDENTITY=- scripts/build-app.sh
```

Quit K1Deck, then replace the copy in `/Applications` with `build/K1Deck.app`.

## Permissions

In System Settings, under Privacy & Security:

- **Input Monitoring**, to use the keyboard's keys and knobs.
- **Accessibility**, to send media keys and hotkeys.

Without a certificate, macOS ties the permissions to one exact build. After installing another one, the switches still look on but do nothing. Clear the old entries, open K1Deck and allow both again:

```sh
tccutil reset ListenEvent com.k1deck.app
tccutil reset Accessibility com.k1deck.app
```

## Files

- Settings and icons: `~/Library/Application Support/K1Deck`
- Rendered icons, safe to delete: `~/Library/Caches/K1Deck`

## Going back to StreamDock

Quit K1Deck and open StreamDock. If both are open, K1Deck leaves the keyboard to StreamDock.

## More

- [Design](docs/superpowers/specs/2026-12-25-k1deck-design.md)
- [Hardware test results and protocol notes](docs/hardware-notes.md)
