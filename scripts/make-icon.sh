#!/bin/sh
# Rebuilds Resources/AppIcon.icns (app icon, with the macOS margin) and Resources/MyLabLogo.png (sidebar logo, no margin)
# from Resources/MyLabIcon.svg. Only needed after the SVG changes; the build script just copies the results.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
cat > "$TMP/render.swift" <<'SWIFT'
import AppKit
// render <svg> <out.png> <pixels> [crop]: transparent background; crop = drop the 100/1024 margin of the macOS grid
let a = CommandLine.arguments
guard let img = NSImage(contentsOfFile: a[1]) else { print("cannot read svg"); exit(1) }
let px = Int(a[3])!
let crop = a.count > 4
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.clear.set(); NSRect(x: 0, y: 0, width: px, height: px).fill(using: .copy)
let m = crop ? 100.0 / 824.0 * Double(px) : 0
let side = crop ? Double(px) * 1024.0 / 824.0 : Double(px)
img.draw(in: NSRect(x: -m, y: -m, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
SWIFT
swiftc -O "$TMP/render.swift" -o "$TMP/render"
SET="$TMP/AppIcon.iconset"
mkdir -p "$SET"
"$TMP/render" "$REPO/Resources/MyLabIcon.svg" "$TMP/master.png" 1024
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/master.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$TMP/master.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$REPO/Resources/AppIcon.icns"
"$TMP/render" "$REPO/Resources/MyLabIcon.svg" "$REPO/Resources/MyLabLogo.png" 256 crop
rm -rf "$TMP"
echo "Wrote Resources/AppIcon.icns and Resources/MyLabLogo.png"
