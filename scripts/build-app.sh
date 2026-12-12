#!/usr/bin/env bash
# Builds NeonDeck.app into dist/. Pass --install to copy it to ~/Applications.
set -euo pipefail

cd "$(dirname "$0")/.."
# Assemble and sign outside the checkout: synced folders such as Documents
# keep adding Finder metadata to the bundle, which codesign rejects.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/NeonDeck.app"
VERSION="$(git describe --tags --always 2>/dev/null || echo 0.1.0)"

swift build -c release --product NeonDeck
BIN="$(swift build -c release --show-bin-path)/NeonDeck"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/NeonDeck"
cp Resources/Fonts/Orbitron.ttf Resources/Fonts/OFL.txt "$APP/Contents/Resources/"

# App icon, drawn by scripts/make-icon.swift.
ICONSET="$(mktemp -d)/NeonDeck.iconset"
mkdir -p "$ICONSET"
swift scripts/make-icon.swift "$ICONSET/icon_512x512@2x.png" >/dev/null
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  [ "$s" = 512 ] || sips -z $d $d "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/NeonDeck.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>NeonDeck</string>
  <key>CFBundleDisplayName</key><string>NeonDeck</string>
  <key>CFBundleIdentifier</key><string>app.neondeck.mac</string>
  <key>CFBundleExecutable</key><string>NeonDeck</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>CFBundleIconFile</key><string>NeonDeck</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ATSApplicationFontsPath</key><string>.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST

# Sign with a real identity when there is one, so macOS sees the same app
# after every rebuild: Keychain "Always Allow" and Screen Recording access
# then stick. Set CODESIGN_IDENTITY to choose one, or "-" for ad-hoc.
IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Apple Development|Developer ID Application/ { print $2; exit }')}"
IDENTITY="${IDENTITY:--}"
xattr -cr "$APP"
codesign --force --sign "$IDENTITY" "$APP"
[ "$IDENTITY" = "-" ] && echo "Signed ad-hoc (no signing identity found)" || echo "Signed with a local identity"
rm -rf dist/NeonDeck.app
mkdir -p dist
ditto "$APP" dist/NeonDeck.app
echo "Built dist/NeonDeck.app"

if [ "${1:-}" = "--install" ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/NeonDeck.app"
  ditto "$APP" "$HOME/Applications/NeonDeck.app"
  codesign --verify --strict "$HOME/Applications/NeonDeck.app"
  echo "Installed to ~/Applications/NeonDeck.app"
fi
