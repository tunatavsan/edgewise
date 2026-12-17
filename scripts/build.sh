#!/usr/bin/env bash
# Builds dist/Kenar.app (release) and signs it. --install replaces ~/Applications/Kenar.app and opens it.
# KENAR_SIGN_IDENTITY overrides the signing identity; a stable identity keeps macOS permissions across rebuilds.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Kenar -Xswiftc -warnings-as-errors
swift build -c release --product KenarNowPlaying -Xswiftc -warnings-as-errors
BIN="$(swift build -c release --show-bin-path)"

APP=dist/Kenar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Kenar" "$APP/Contents/MacOS/Kenar"
# The now-playing reader: /usr/bin/perl loads it, so it is signed on its own, before the app seals it.
cp "$BIN/libKenarNowPlaying.dylib" "$APP/Contents/Frameworks/libKenarNowPlaying.dylib"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# KENAR_SIGN_IDENTITY=- forces an ad-hoc signature (use it for a build you hand to others: a development
# certificate carries your name and team ID).
if [[ -n "${KENAR_SIGN_IDENTITY+set}" ]]; then
    IDENTITY="$KENAR_SIGN_IDENTITY"
else
    IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
fi
[[ "$IDENTITY" == "-" ]] && IDENTITY=""
codesign --force --sign "${IDENTITY:--}" "$APP/Contents/Frameworks/libKenarNowPlaying.dylib"
codesign --force --options runtime --entitlements Resources/Kenar.entitlements --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
if [[ -n "$IDENTITY" ]]; then echo "Built $APP (signed)"; else echo "Built $APP (ad-hoc signed)"; fi

if [[ "${1:-}" == "--install" ]]; then
    TARGET="$HOME/Applications/Kenar.app"
    pkill -x Kenar 2>/dev/null || true
    sleep 0.5
    "$APP/Contents/MacOS/Kenar" --release >/dev/null
    rm -rf "$TARGET"
    ditto "$APP" "$TARGET"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET"
    open "$TARGET"
    echo "Installed $TARGET"
fi
