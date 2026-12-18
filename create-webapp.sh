#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME=""
APP_URL=""
APP_ICON=""
MENU_ICON=""
MENU_STYLE="color"
WIDTH="1180"
HEIGHT="760"
OUT_DIR="$HOME/Applications"

usage() {
    cat <<EOF
Usage:
  $0 --name <Name> --url <URL> [--icon <app.icns|png>] [--menu-icon <menubar.png>] [--menu-style color|template] [--width 1180] [--height 760] [--out-dir ~/Applications]

Example:
  $0 --name "YouTube" --url "https://www.youtube.com" \\
     --icon /path/to/appIcon.icns --menu-icon /path/to/raw.png
EOF
    exit 2
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --name) APP_NAME="$2"; shift 2 ;;
        --url) APP_URL="$2"; shift 2 ;;
        --icon) APP_ICON="$2"; shift 2 ;;
        --menu-icon) MENU_ICON="$2"; shift 2 ;;
        --menu-style) MENU_STYLE="$2"; shift 2 ;;
        --width) WIDTH="$2"; shift 2 ;;
        --height) HEIGHT="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        -h|--help) usage ;;
        *) echo "Unknown arg: $1" >&2; usage ;;
    esac
done

if [[ -z "$APP_NAME" || -z "$APP_URL" ]]; then
    usage
fi

# Compile shared binary template once (or when Swift source is newer)
BIN_CACHE="$SCRIPT_DIR/MenuBarWebApp"
if [[ ! -x "$BIN_CACHE" || "$SCRIPT_DIR/MenuBarWebApp.swift" -nt "$BIN_CACHE" ]]; then
    echo "Compiling MenuBarWebApp..."
    /usr/bin/swiftc -O "$SCRIPT_DIR/MenuBarWebApp.swift" -o "$BIN_CACHE"
fi

SLUG="$(echo "$APP_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-//;s/-$//')"
BUNDLE_ID="com.local.menubar-webapp.${SLUG}"
APP_BUNDLE="${OUT_DIR}/${APP_NAME}.app"

echo "Creating ${APP_BUNDLE} (${BUNDLE_ID})..."
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_CACHE" "$APP_BUNDLE/Contents/MacOS/MenuBarWebApp"
chmod 755 "$APP_BUNDLE/Contents/MacOS/MenuBarWebApp"

# App icon (.icns)
if [[ -n "$APP_ICON" && -f "$APP_ICON" ]]; then
    if [[ "$APP_ICON" == *.icns ]]; then
        cp "$APP_ICON" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
    else
        TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
        mkdir -p "$TMP_ICONSET"
        for s in 16 32 128 256 512; do
            sips -z "$s" "$s" "$APP_ICON" --out "$TMP_ICONSET/icon_${s}x${s}.png" >/dev/null
            s2=$((s * 2))
            sips -z "$s2" "$s2" "$APP_ICON" --out "$TMP_ICONSET/icon_${s}x${s}@2x.png" >/dev/null
        done
        iconutil -c icns "$TMP_ICONSET" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
        rm -rf "$(dirname "$TMP_ICONSET")"
    fi
fi

# Menu bar icon
if [[ -n "$MENU_ICON" && -f "$MENU_ICON" ]]; then
    cp "$MENU_ICON" "$APP_BUNDLE/Contents/Resources/menubar.png"
elif [[ -n "$APP_ICON" && -f "$APP_ICON" ]]; then
    cp "$APP_ICON" "$APP_BUNDLE/Contents/Resources/menubar.png"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>MenuBarWebApp</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>MBWTitle</key>
    <string>${APP_NAME}</string>
    <key>MBWUrl</key>
    <string>${APP_URL}</string>
    <key>MBWWidth</key>
    <real>${WIDTH}</real>
    <key>MBWHeight</key>
    <real>${HEIGHT}</real>
    <key>MBWMenuIcon</key>
    <string>menubar.png</string>
    <key>MBWMenuIconStyle</key>
    <string>${MENU_STYLE}</string>
</dict>
</plist>
PLIST

/usr/bin/codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE" >/dev/null 2>&1 || true
touch "$APP_BUNDLE"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Done! Created: ${APP_BUNDLE}"
echo "Launch it via Spotlight / Finder, or run: open \"${APP_BUNDLE}\""
