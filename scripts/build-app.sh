#!/bin/sh
# Builds "My Lab.app" from SwiftPM (Command Line Tools are enough, no Xcode project).
# Output: dist/My Lab.app
# Icon: Resources/AppIcon.icns (rebuild it from Resources/MyLabIcon.svg with scripts/make-icon.sh).
set -eu

REPO=$(cd "$(dirname "$0")/.." && pwd)
APP="$REPO/dist/My Lab.app"
# Version: SOUL_LAB_VERSION, else the latest git tag (v1.9.1 → 1.9.1), else 1.0.0.
TAG=$(git -C "$REPO" describe --tags --abbrev=0 2>/dev/null || true)
VERSION=${SOUL_LAB_VERSION:-${TAG#v}}
VERSION=${VERSION:-1.0.0}
BUILD=$(date -u +%Y%m%d%H%M)

cd "$REPO"
swift build -c release --product SoulEvolutionLab
BIN="$(swift build -c release --show-bin-path)/SoulEvolutionLab"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SoulEvolutionLab"
cp "$REPO/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$REPO/Resources/MyLabLogo.png" "$APP/Contents/Resources/MyLabLogo.png"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>vn.soulcore.evolutionlab</string>
  <key>CFBundleName</key><string>My Lab</string>
  <key>CFBundleDisplayName</key><string>My Lab</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>SoulEvolutionLab</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleDevelopmentRegion</key><string>vi</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>My Lab · Local Control Plane</string>
</dict></plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

IDENTITY=${SOUL_LAB_SIGN_IDENTITY:-}
if [ -z "$IDENTITY" ] && security find-certificate -c "SoulCore Local Signing" >/dev/null 2>&1; then
  IDENTITY="SoulCore Local Signing"
fi
if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ]; then
  codesign -f -s "$IDENTITY" --options runtime --timestamp=none --identifier vn.soulcore.evolutionlab "$APP"
  echo "Signed with: $IDENTITY"
else
  codesign --force --sign - --identifier vn.soulcore.evolutionlab "$APP"
  echo "Signed ad-hoc"
fi

codesign --verify --strict "$APP"
echo "Built: $APP"
echo "Run:   open \"$APP\""
