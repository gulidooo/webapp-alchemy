#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_BUNDLE="$HOME/Applications/WebApp Alchemy.app"
BUNDLE_ID="com.local.webapp-alchemy"

# 1. Ensure embedded MenuBarWebApp runtime binary is compiled
RUNTIME_BIN="$SCRIPT_DIR/MenuBarWebApp"
if [[ ! -x "$RUNTIME_BIN" || "$SCRIPT_DIR/MenuBarWebApp.swift" -nt "$RUNTIME_BIN" ]]; then
    echo "Compiling MenuBarWebApp runtime..."
    /usr/bin/swiftc -O "$SCRIPT_DIR/MenuBarWebApp.swift" -o "$RUNTIME_BIN"
fi

# 2. Build Studio app bundle
echo "Compiling WebApp Alchemy..."
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
/usr/bin/swiftc -O -parse-as-library "$SCRIPT_DIR/StudioApp.swift" -o "$APP_BUNDLE/Contents/MacOS/WebAppAlchemy"

# Embed MenuBarWebApp runtime inside WebApp Alchemy so it is 100% self-contained
cp "$RUNTIME_BIN" "$APP_BUNDLE/Contents/Resources/MenuBarWebApp"
chmod 755 "$APP_BUNDLE/Contents/Resources/MenuBarWebApp" "$APP_BUNDLE/Contents/MacOS/WebAppAlchemy"

# 3. Generate a clean warm-white Studio app icon
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
/usr/bin/swift - "$TMP_DIR/studio.png" <<'SWIFT'
import AppKit
import CoreGraphics

let outPath = CommandLine.arguments[1]
let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tileRect, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 24, color: CGColor(colorSpace: cs, components: [0, 0, 0, 0.22])!)
ctx.addPath(tilePath)
ctx.setFillColor(CGColor(colorSpace: cs, components: [0.976, 0.965, 0.941, 1.0])!)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
let grad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(colorSpace: cs, components: [0.988, 0.984, 0.969, 1.0])!,
        CGColor(colorSpace: cs, components: [0.953, 0.937, 0.902, 1.0])!
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

// Draw stylized macOS menu bar + popover window graphic
let barRect = CGRect(x: 200, y: 690, width: 624, height: 76)
let barPath = CGPath(roundedRect: barRect, cornerWidth: 26, cornerHeight: 26, transform: nil)
ctx.addPath(barPath)
ctx.setFillColor(CGColor(colorSpace: cs, components: [0.16, 0.17, 0.20, 1.0])!)
ctx.fillPath()

// Menu bar status dot
ctx.setFillColor(CGColor(colorSpace: cs, components: [0.95, 0.32, 0.30, 1.0])!)
ctx.fillEllipse(in: CGRect(x: 740, y: 710, width: 36, height: 36))
ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.75])!)
ctx.fillEllipse(in: CGRect(x: 684, y: 714, width: 28, height: 28))

// Floating WebApp card below menu bar
let winRect = CGRect(x: 230, y: 240, width: 564, height: 410)
let winPath = CGPath(roundedRect: winRect, cornerWidth: 44, cornerHeight: 44, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: CGColor(colorSpace: cs, components: [0.15, 0.12, 0.28, 0.18])!)
ctx.addPath(winPath)
ctx.setFillColor(CGColor(colorSpace: cs, components: [0.42, 0.34, 0.88, 1.0])!)
ctx.fillPath()
ctx.restoreGState()

// Globe / play accent inside card
ctx.setFillColor(CGColor(colorSpace: cs, components: [1.0, 1.0, 1.0, 0.94])!)
let tri = CGMutablePath()
tri.move(to: CGPoint(x: 465, y: 365))
tri.addLine(to: CGPoint(x: 465, y: 525))
tri.addLine(to: CGPoint(x: 600, y: 445))
tri.closeSubpath()
ctx.addPath(tri)
ctx.fillPath()

ctx.restoreGState()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
SWIFT

ICONSET="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
    sips -z "$s" "$s" "$TMP_DIR/studio.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    s2=$((s * 2))
    sips -z "$s2" "$s2" "$TMP_DIR/studio.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>WebAppAlchemy</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleName</key>
    <string>WebApp Alchemy</string>
    <key>CFBundleDisplayName</key>
    <string>WebApp Alchemy</string>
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
</dict>
</plist>
PLIST

/usr/bin/codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE" >/dev/null 2>&1 || true
touch "$APP_BUNDLE"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Done! Installed: $APP_BUNDLE"
