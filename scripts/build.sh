#!/usr/bin/env bash
# Builds dist/Edgewise.app (release) and signs it. --install replaces ~/Applications/Edgewise.app and opens it.
# EDGEWISE_SIGN_IDENTITY overrides the signing identity; a stable identity keeps macOS permissions across rebuilds.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Edgewise -Xswiftc -warnings-as-errors
swift build -c release --product EdgewiseNowPlaying -Xswiftc -warnings-as-errors
BIN="$(swift build -c release --show-bin-path)"

APP=dist/Edgewise.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/Edgewise" "$APP/Contents/MacOS/Edgewise"
# The now-playing reader: /usr/bin/perl loads it, so it is signed on its own, before the app seals it.
cp "$BIN/libEdgewiseNowPlaying.dylib" "$APP/Contents/Frameworks/libEdgewiseNowPlaying.dylib"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# The icon is an Icon Composer document; actool (Xcode) compiles it into Assets.car with an .icns fallback.
ICON_WORK="$(mktemp -d)"
if xcrun actool Resources/Edgewise.icon --compile "$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon Edgewise --output-partial-info-plist "$ICON_WORK/icon.plist" >/dev/null; then
    :
else
    echo "warning: actool could not compile the icon (it needs Xcode); the app gets the generic icon" >&2
fi
rm -rf "$ICON_WORK"

# EDGEWISE_SIGN_IDENTITY=- forces an ad-hoc signature (use it for a build you hand to others: a development
# certificate carries your name and team ID).
if [[ -n "${EDGEWISE_SIGN_IDENTITY+set}" ]]; then
    IDENTITY="$EDGEWISE_SIGN_IDENTITY"
else
    IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
fi
[[ "$IDENTITY" == "-" ]] && IDENTITY=""
codesign --force --sign "${IDENTITY:--}" "$APP/Contents/Frameworks/libEdgewiseNowPlaying.dylib"
codesign --force --options runtime --entitlements Resources/Edgewise.entitlements --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
if [[ -n "$IDENTITY" ]]; then echo "Built $APP (signed)"; else echo "Built $APP (ad-hoc signed)"; fi

if [[ "${1:-}" == "--install" ]]; then
    TARGET="$HOME/Applications/Edgewise.app"
    pkill -x Edgewise 2>/dev/null || true
    # Wait for the old copy to finish quitting: a new copy that still sees it running leaves at once.
    for _ in {1..50}; do pgrep -x Edgewise >/dev/null || break; sleep 0.1; done
    "$APP/Contents/MacOS/Edgewise" --release >/dev/null
    rm -rf "$TARGET"
    ditto "$APP" "$TARGET"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET"
    open "$TARGET"
    echo "Installed $TARGET"
    # The app must still be running a few seconds later, idle, with no isolation trap in its log.
    sleep 4
    PID="$(pgrep -x Edgewise || true)"
    TRAPS="$(/usr/bin/log show --last 10s --predicate 'process == "Edgewise"' 2>/dev/null | grep -c 'BUG IN CLIENT' || true)"
    CPU="$([[ -n "$PID" ]] && ps -o %cpu= -p "$PID" | tr -d ' ' || echo 0)"
    if [[ -z "$PID" || "$TRAPS" != "0" || "${CPU%.*}" -gt 50 ]]; then
        echo "error: Edgewise is not healthy after launch (pid ${PID:-none}, cpu ${CPU}%, traps $TRAPS)" >&2
        [[ -n "$PID" ]] && kill -9 "$PID"
        "$APP/Contents/MacOS/Edgewise" --release >/dev/null
        exit 1
    fi
    echo "Running as process $PID, cpu ${CPU}%"
fi
