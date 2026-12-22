#!/bin/bash
# Builds the native app into dist/mac/Dzinde.app.   CONFIG=debug packaging/macos.sh for a quicker build.
# Signed ad hoc, for this Mac. To give it to others, sign with a Developer ID and notarize.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-release}
swift build -c "$CONFIG" --product DzindeMac
BIN=$(swift build -c "$CONFIG" --show-bin-path)
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
APP="$WORK/Dzinde.app"; RES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RES"
cp "$BIN/DzindeMac" "$APP/Contents/MacOS/Dzinde"
cp Sources/DzindeMac/Resources/* "$RES/"

# App icon and accent colour. The system uses the accent only while the user's own setting is Multicolour.
SET="$WORK/Assets.xcassets"; mkdir -p "$SET/AppIcon.appiconset" "$SET/AccentColor.colorset"
echo '{"info":{"author":"xcode","version":1}}' > "$SET/Contents.json"
images=""
for size in 16 32 128 256 512; do for scale in 1 2; do
  px=$((size * scale)); sips -z $px $px packaging/icon.png --out "$SET/AppIcon.appiconset/$px.png" >/dev/null
  images+="{\"idiom\":\"mac\",\"size\":\"${size}x${size}\",\"scale\":\"${scale}x\",\"filename\":\"$px.png\"},"
done; done
echo "{\"images\":[${images%,}],\"info\":{\"author\":\"xcode\",\"version\":1}}" > "$SET/AppIcon.appiconset/Contents.json"
color() { echo "\"color\":{\"color-space\":\"srgb\",\"components\":{\"red\":\"$1\",\"green\":\"$2\",\"blue\":\"$3\",\"alpha\":\"1.0\"}}"; }
echo "{\"colors\":[{\"idiom\":\"universal\",$(color 0x26 0x6D 0x4E)},{\"idiom\":\"universal\",\"appearances\":[{\"appearance\":\"luminosity\",\"value\":\"dark\"}],$(color 0x5B 0xC4 0x96)}],\"info\":{\"author\":\"xcode\",\"version\":1}}" > "$SET/AccentColor.colorset/Contents.json"
xcrun actool "$SET" --compile "$RES" --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon --accent-color AccentColor \
  --output-partial-info-plist "$WORK/partial.plist" --errors --output-format human-readable-text >&2

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Dzinde</string>
  <key>CFBundleDisplayName</key><string>Dzinde</string>
  <key>CFBundleIdentifier</key><string>org.dzinde.mac</string>
  <key>CFBundleExecutable</key><string>Dzinde</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>2.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>NSAccentColorName</key><string>AccentColor</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.reference</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleURLTypes</key><array>
    <dict><key>CFBundleURLName</key><string>Dzinde Help</string><key>CFBundleURLSchemes</key><array><string>dzinde-help</string></array></dict>
  </array>
  <key>CFBundleDocumentTypes</key><array>
    <dict><key>CFBundleTypeName</key><string>Family Tree</string><key>CFBundleTypeExtensions</key><array><string>rmtree</string></array>
      <key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Alternate</string></dict>
    <dict><key>CFBundleTypeName</key><string>GEDCOM or Gramps File</string>
      <key>CFBundleTypeExtensions</key><array><string>ged</string><string>gedcom</string><string>gramps</string><string>gpkg</string></array>
      <key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string></dict>
    <dict><key>CFBundleTypeName</key><string>RootsMagic Backup</string><key>CFBundleTypeExtensions</key><array><string>rmbackup</string></array>
      <key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string></dict>
  </array>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
mkdir -p dist/mac
rm -rf dist/mac/Dzinde.app
cp -R "$APP" dist/mac/
echo "Built dist/mac/Dzinde.app ($CONFIG)"
