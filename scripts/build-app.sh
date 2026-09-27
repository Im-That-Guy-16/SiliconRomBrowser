#!/bin/zsh
# Builds "Game Browser.app" into ./build. Pass --install to copy it to /Applications.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/build/Game Browser.app"

swift build -c release --product GameBrowser
BINARY="$(swift build -c release --product GameBrowser --show-bin-path)/GameBrowser"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/GameBrowser"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Sign with the local identity from scripts/setup-signing.sh when it exists, so macOS keeps Accessibility and
# Bluetooth permissions across rebuilds. Otherwise fall back to an ad-hoc signature.
KEYCHAIN="$HOME/Library/Keychains/gamebrowser-signing.keychain-db"
IDENTITY=""
if [[ -f "$KEYCHAIN" ]]; then
    security unlock-keychain -p "gamebrowser-local" "$KEYCHAIN"
    IDENTITY="$(security find-identity -p codesigning "$KEYCHAIN" | awk '/Game Browser Local Signing/ { print $2; exit }')"
fi
if [[ -n "$IDENTITY" ]]; then
    codesign --force --deep --sign "$IDENTITY" "$APP"
    echo "Signed with Game Browser Local Signing"
else
    codesign --force --deep --sign - "$APP"
    echo "Signed ad-hoc (run scripts/setup-signing.sh to keep permissions across rebuilds)"
fi

echo "Built $APP"

# Restart the controller watcher (Settings → Controller) so it runs the new build.
WATCHER="gui/$(id -u)/com.itsyourguy.GameBrowser.controller-watcher"
if launchctl print "$WATCHER" >/dev/null 2>&1; then
    launchctl kickstart -k "$WATCHER" && echo "Restarted controller watcher"
fi

if [[ "${1:-}" == "--install" ]]; then
    rm -rf "/Applications/Game Browser.app"
    cp -R "$APP" "/Applications/Game Browser.app"
    echo "Installed to /Applications/Game Browser.app"
fi
