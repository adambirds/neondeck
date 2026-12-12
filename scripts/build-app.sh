#!/usr/bin/env bash
# Builds the Mac app into dist/.
#
#   scripts/build-app.sh              local dev build: dist/NeonDeck Dev.app
#   scripts/build-app.sh --install    installs it in /Applications instead
#   scripts/build-app.sh --release    release build: dist/NeonDeck.app
#
# --install skips dist/: in a synced folder (iCloud Documents) every
# rebuild there leaves conflict copies ("NeonDeck 2.app") that Spotlight
# and Launchpad then list.
#
# Dev builds are a separate app (app.neondeck.mac.dev) with a DEV icon. They
# share the stable app's settings, never update themselves, and opening one
# quits the other. Release builds are what GitHub releases ship (see
# .github/workflows/release.yml); they update from the releases' appcast.
#
# Environment:
#   VERSION            marketing version (default: git describe, without v)
#   BUILD_NUMBER       CFBundleVersion, must rise each release
#                      (default: the commit count)
#   CODESIGN_IDENTITY  certificate to sign with; "-" for ad-hoc (default: the
#                      first Developer ID Application or Apple Development one)
set -euo pipefail

cd "$(dirname "$0")/.."

RELEASE=false
INSTALL=false
for arg in "$@"; do
  case "$arg" in
    --release) RELEASE=true ;;
    --install) INSTALL=true ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

FEED_URL="https://github.com/adambirds/neondeck/releases/latest/download/appcast.xml"
# Public half of the update-signing key; the private half signs each release.
ED_PUBLIC_KEY="ay6T0nU4ePGUlamlWsYGjTNUBckWv9YoEKGj1yaFAnE="

if $RELEASE; then
  NAME="NeonDeck" BUNDLE_ID="app.neondeck.mac"
else
  NAME="NeonDeck Dev" BUNDLE_ID="app.neondeck.mac.dev"
fi
VERSION="${VERSION:-$(git describe --tags --always 2>/dev/null || echo 0.1.0)}"
VERSION="${VERSION#v}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

# Assemble and sign outside the checkout: synced folders such as Documents
# keep adding Finder metadata to the bundle, which codesign rejects.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/$NAME.app"

swift build -c release --product NeonDeck
BIN_DIR="$(swift build -c release --show-bin-path)"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/NeonDeck" "$APP/Contents/MacOS/NeonDeck"
cp Resources/Fonts/Orbitron.ttf Resources/Fonts/OFL.txt "$APP/Contents/Resources/"
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

# App icon, drawn by scripts/make-icon.swift.
ICONSET="$STAGE/NeonDeck.iconset"
mkdir -p "$ICONSET"
swift scripts/make-icon.swift "$ICONSET/icon_512x512@2x.png" "$($RELEASE || echo dev)" >/dev/null
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  [ "$s" = 512 ] || sips -z $d $d "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/NeonDeck.icns"
rm -rf "$ICONSET"

UPDATE_KEYS=""
if $RELEASE; then
  UPDATE_KEYS="
  <key>SUFeedURL</key><string>${FEED_URL}</string>
  <key>SUPublicEDKey</key><string>${ED_PUBLIC_KEY}</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUScheduledCheckInterval</key><integer>21600</integer>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>${NAME}</string>
  <key>CFBundleDisplayName</key><string>${NAME}</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>NeonDeck</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>CFBundleIconFile</key><string>NeonDeck</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ATSApplicationFontsPath</key><string>.</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>${UPDATE_KEYS}
</dict>
</plist>
PLIST

# Sign with a real identity when there is one, so macOS sees the same app
# after every rebuild: Keychain "Always Allow" and Screen Recording access
# then stick.
IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null \
  | awk -F'"' '/Developer ID Application|Apple Development/ { print $2; exit }')}"
IDENTITY="${IDENTITY:--}"
SIGN=(codesign --force --sign "$IDENTITY" --options runtime)
case "$IDENTITY" in
  "Developer ID Application"*) SIGN+=(--timestamp) ;;
  *) SIGN+=(--timestamp=none) ;;
esac

xattr -cr "$APP"
# Inside out: Sparkle's helpers, the framework, then the app.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
for helper in "$SPARKLE"/XPCServices/*.xpc; do
  "${SIGN[@]}" --preserve-metadata=entitlements "$helper"
done
"${SIGN[@]}" "$SPARKLE/Autoupdate" "$SPARKLE/Updater.app"
"${SIGN[@]}" "$APP/Contents/Frameworks/Sparkle.framework"
"${SIGN[@]}" "$APP"
codesign --verify --deep --strict "$APP"
[ "$IDENTITY" = "-" ] && echo "Signed ad-hoc (no signing identity found)" || echo "Signed with a local identity"

if $INSTALL; then
  DEST="/Applications"
  rm -rf "${DEST:?}/$NAME.app"
  ditto "$APP" "$DEST/$NAME.app"
  codesign --verify --strict "$DEST/$NAME.app"
  echo "Installed $DEST/$NAME.app ($VERSION, build $BUILD_NUMBER)"
else
  rm -rf "dist/$NAME.app"
  mkdir -p dist
  ditto "$APP" "dist/$NAME.app"
  echo "Built dist/$NAME.app ($VERSION, build $BUILD_NUMBER)"
fi
