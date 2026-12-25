#!/bin/sh
# Builds build/K1Deck.app and signs it. It does not install it.
#
# SIGN_IDENTITY names the signing identity; "-" signs ad hoc. Without it, the first Apple Development
# identity in the keychain is used, so that macOS keeps the app's permissions between builds.
set -eu

cd "$(dirname "$0")/.."

identity=${SIGN_IDENTITY:-}
if [ -z "$identity" ]; then
    # The hash, as two certificates can carry the same name.
    identity=$(security find-identity -v -p codesigning | awk '/"Apple Development/ { print $2; exit }')
fi
if [ -z "$identity" ]; then
    echo "error: no Apple Development signing identity found. Set SIGN_IDENTITY to use another one." >&2
    exit 1
fi

swift build -c release --product K1Deck
binaries=$(swift build -c release --show-bin-path)

app=build/K1Deck.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$binaries/K1Deck" "$app/Contents/MacOS/K1Deck"
cp Support/Info.plist "$app/Contents/Info.plist"
codesign --force --sign "$identity" "$app"

echo "Built $app"
