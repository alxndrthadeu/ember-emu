#!/bin/bash
# Raw pictures of Ember for Mac for the App Store, with only the demo
# game: a Debug copy under its own bundle id, so it has its own
# container and never sees the player's library. The app pictures its
# own windows (EmberMac/DevelopmentScript.swift): no screen recording
# permission. scripts/compose-mac-screenshots.swift then frames them.
#
# Usage: scripts/mac-screenshots.sh <work dir> [lang ...]   (default: pt-BR en)
# Output: <work dir>/raw/<lang>/{title,talk,menu,library}.png
#
# Two pictures come from the iPhone simulator, by hand, into the same
# folder: controller.png (Mac tab › Control, with a game open in this
# copy) and phone.png (the demo game in portrait).
set -euo pipefail
cd "$(dirname "$0")/.."

work="${1:?usage: mac-screenshots.sh <work dir> [lang ...]}"
shift
[ "$#" -eq 0 ] && set -- pt-BR en
id=com.alexandrethadeu.ember.shots
data="$HOME/Library/Containers/$id/Data"
app="$work/build/Build/Products/Debug/Ember.app"
mkdir -p "$work"

# Sandboxed, or it would use the real Documents folder.
cat > "$work/shots.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.network.client</key><true/>
<key>com.apple.security.network.server</key><true/>
</dict></plist>
PLIST
xcodebuild -project Ember.xcodeproj -scheme EmberMac -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$work/build" build -quiet \
    PRODUCT_BUNDLE_IDENTIFIER=$id CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
    CODE_SIGN_ENTITLEMENTS="$work/shots.entitlements" ENABLE_HARDENED_RUNTIME=NO
codesign -d --entitlements - "$app" 2>/dev/null | grep -q app-sandbox || { echo "not sandboxed: stopping" >&2; exit 1; }

quit() { pkill -f "$app/Contents/MacOS/Ember" || true; sleep 1; }
set_default() { defaults write "$data/Library/Preferences/$id" "$@"; }

quit
if [ ! -d "$data/Documents/Games/A Última Brasa" ]; then
    open -n "$app" --env EMBER_INSTALL_DEMO=1; sleep 7; quit
fi
set_default settings.gameSound -bool NO
set_default NSRequiresAquaSystemAppearance -bool YES

for lang in "$@"; do
    out="$work/raw/$lang"
    mkdir -p "$out"
    set_default AppleLanguages -array "$lang"
    title="A Última Brasa"
    [ "$lang" = en ] && title="The Last Ember"
    set_default library.customTitles -dict "A Última Brasa" "$title"
    # The cover shows the game's text: made again in each language.
    rm -rf "$data"/tmp/*.png "$data/Library/Application Support/Covers"
    # The fire and the cat, then the game's menu, then a save state.
    open -n "$app" --env EMBER_MUTE=1 --env EMBER_PLAY=1 \
        --env EMBER_SCRIPT="10:window:title,0.3:enter,3:up,0.6:up,0.6:up,0.6:left,0.6:left,0.8:enter,2.5:window:talk,0.3:cover,1:enter,2:enter,2:enter,2:save:1,2:esc,1.5:window:menu,1:quit"
    sleep 34
    quit
    open -n "$app" --env EMBER_WINDOW=4:library
    sleep 6
    quit
    cp "$data"/tmp/*.png "$out/"
    ls "$out"
done
