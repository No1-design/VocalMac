#!/bin/bash
set -e

echo "Building MacPilot..."
swift build -c release

APP_DIR="$HOME/Applications/MacPilot.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

# Copy compiled binary
cp .build/release/MacPilot "$MACOS_DIR/MacPilot"

# Generate custom native macOS AppIcon.icns via Swift CoreGraphics + iconutil
ICONSET_DIR=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'ICONSCRIPT'
import AppKit

let outDir = CommandLine.arguments[1]
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func renderIcon(px: Int) -> Data? {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px)

    // macOS Squircle Background
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = s * 0.22
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    let colors = [
        CGColor(red: 0.05, green: 0.11, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.08, green: 0.28, blue: 0.58, alpha: 1.0),
        CGColor(red: 0.04, green: 0.65, blue: 0.85, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: s, y: s), options: [])
    ctx.restoreGState()

    // Subtle rim border
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 0.4, green: 0.85, blue: 1.0, alpha: 0.45))
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()

    // Glowing AI Waveform Bars
    let barHeights: [CGFloat] = [0.22, 0.42, 0.58, 0.34, 0.50, 0.26]
    let barCount = CGFloat(barHeights.count)
    let totalWidth = s * 0.50
    let barWidth = totalWidth / (barCount * 1.65)
    let gap = barWidth * 0.65
    let startX = (s - (barCount * barWidth + (barCount - 1) * gap)) / 2.0

    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96))
    for (i, hRatio) in barHeights.enumerated() {
        let bh = s * hRatio
        let bx = startX + CGFloat(i) * (barWidth + gap)
        let by = (s - bh) / 2.0
        let barRect = CGRect(x: bx, y: by, width: barWidth, height: bh)
        let barPath = CGPath(roundedRect: barRect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
        ctx.addPath(barPath)
        ctx.fillPath()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (name, px) in sizes {
    if let png = renderIcon(px: px) {
        let fileURL = URL(fileURLWithPath: outDir).appendingPathComponent(name)
        try? png.write(to: fileURL)
    }
}
ICONSCRIPT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$(dirname "$ICONSET_DIR")"

# Write Info.plist with custom AppIcon and usage descriptions
cat << 'PLIST' > "$CONTENTS_DIR/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"\>
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>MacPilot</string>
    <key>CFBundleIdentifier</key>
    <string>com.qiangsea.MacPilot</string>
    <key>CFBundleName</key>
    <string>MacPilot</string>
    <key>CFBundleDisplayName</key>
    <string>MacPilot</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleVersion</key>
    <string>2.0</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>MacPilot needs microphone access to listen for voice commands.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>MacPilot uses speech recognition to transcribe your voice commands locally.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>MacPilot controls system settings, windows, and apps on your behalf.</string>
</dict>
</plist>
PLIST

# Persistent local code signing so macOS TCC permissions survive rebuilds
CERT_NAME="MacPilot Local Signer"
if ! security find-identity -v -p codesigning | grep -q "$CERT_NAME"; then
    TMP_CFG=$(mktemp)
    cat << 'CERTCFG' > "$TMP_CFG"
[ req ]
default_bits       = 2048
distinguished_name = req_distinguished_name
prompt             = no
[ req_distinguished_name ]
CN = MacPilot Local Signer
[ extensions ]
keyUsage = digitalSignature
extendedKeyUsage = codeSigning
CERTCFG
    TMP_KEY=$(mktemp)
    TMP_CRT=$(mktemp)
    TMP_P12=$(mktemp)
    openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP_KEY" -out "$TMP_CRT" -days 3650 -config "$TMP_CFG" -extensions extensions 2>/dev/null
    openssl pkcs12 -export -out "$TMP_P12" -inkey "$TMP_KEY" -in "$TMP_CRT" -passout pass:macpilot 2>/dev/null
    security import "$TMP_P12" -k ~/Library/Keychains/login.keychain-db -P macpilot -T /usr/bin/codesign 2>/dev/null || true
    rm -f "$TMP_CFG" "$TMP_KEY" "$TMP_CRT" "$TMP_P12"
fi

if security find-identity -v -p codesigning | grep -q "$CERT_NAME"; then
    codesign --force --deep --sign "$CERT_NAME" "$APP_DIR"
else
    codesign --force --deep --sign - "$APP_DIR"
fi

# Package distributable MacPilot.dmg on Desktop
echo "Packaging MacPilot.dmg..."
DMG_STAGE=$(mktemp -d)
cp -R "$APP_DIR" "$DMG_STAGE/MacPilot.app"
ln -s /Applications "$DMG_STAGE/Applications"
DMG_OUT="$HOME/Desktop/MacPilot.dmg"
rm -f "$DMG_OUT"
hdiutil create -volname "MacPilot" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT" >/dev/null
rm -rf "$DMG_STAGE"

echo "Done! App installed at $APP_DIR and installer created at $DMG_OUT"
