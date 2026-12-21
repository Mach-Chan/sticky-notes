#!/bin/bash
# Builds StickyNotes and packages it into a double-clickable .app bundle.
#
# With no settings this produces the production app 「便利贴.app」, which uses
# the real notes folder. Any other build can be packaged side by side:
#
#   APP_NAME=便利贴预览 BUNDLE_ID=com.smallpluggins.stickynotes.preview \
#   SANDBOX_HOME="$HOME/便利贴预览数据" APP_DIR=/path/to/便利贴预览.app ./build.sh
#
#   APP_NAME       display name                (default 便利贴)
#   BUNDLE_ID      bundle identifier           (default com.smallpluggins.stickynotes)
#   APP_DIR        output bundle path          (default "$APP_NAME.app")
#   SANDBOX_HOME   folder that holds this build's notes, archive and preferences
#                  (baked into Info.plist as StickyNotesHome)
#   REMINDERS      on | off: the 12:00 / 18:00 reminders (default: on only for production)
set -e
cd "$(dirname "$0")"

PRODUCTION_BUNDLE_ID="com.smallpluggins.stickynotes"
APP_NAME="${APP_NAME:-便利贴}"
BUNDLE_ID="${BUNDLE_ID:-$PRODUCTION_BUNDLE_ID}"
APP_DIR="${APP_DIR:-$APP_NAME.app}"
SANDBOX_HOME="${SANDBOX_HOME:-}"
REMINDERS="${REMINDERS:-}"
BUILD_DIR=".build/release"

if [ "$BUNDLE_ID" != "$PRODUCTION_BUNDLE_ID" ] && [ "$APP_NAME" = "便利贴" ]; then
    echo "error: a non-production BUNDLE_ID needs its own APP_NAME" >&2
    exit 1
fi

EXTRA_KEYS=""
if [ -n "$SANDBOX_HOME" ]; then
    EXTRA_KEYS+="    <key>StickyNotesHome</key>
    <string>$SANDBOX_HOME</string>
"
fi
case "$REMINDERS" in
    on)  EXTRA_KEYS+="    <key>StickyNotesReminders</key>
    <true/>
" ;;
    off) EXTRA_KEYS+="    <key>StickyNotesReminders</key>
    <false/>
" ;;
    "") ;;
    *) echo "error: REMINDERS must be on or off" >&2; exit 1 ;;
esac

ICON="Resources/AppIcon.icns"
if [ ! -f "$ICON" ] || [ "Scripts/make_icon.swift" -nt "$ICON" ]; then
    echo "==> Generating app icon…"
    mkdir -p Resources
    swift Scripts/make_icon.swift Resources
fi

echo "==> Compiling (release)…"
swift build -c release

echo "==> Assembling $APP_DIR…"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

cp "$BUILD_DIR/StickyNotes" "$APP_DIR/Contents/MacOS/StickyNotes"
cp "$ICON" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>StickyNotes</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleVersion</key>
    <string>1.1</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
$EXTRA_KEYS</dict>
</plist>
PLIST

plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null

# Ad-hoc code signature so macOS lets it launch without quarantine hassles.
codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true

echo "==> Done: $(cd "$(dirname "$APP_DIR")" && pwd)/$(basename "$APP_DIR")"
"$APP_DIR/Contents/MacOS/StickyNotes" --print-environment | sed 's/^/    /'
