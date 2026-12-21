#!/bin/bash
# Builds the website version of WhisperMax: archives it, signs it with the Developer ID certificate,
# has Apple notarize it, zips it, and updates the website files in docs/.
# Needs Xcode signed in to the Apple developer account (Xcode, Settings, Accounts).
# Usage: scripts/build-app.sh [version]
# Then publish the zip as a GitHub release and push docs/ (see README, Releasing).
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)
VERSION=${1:-$(cat VERSION)}
BUILD_NUMBER=${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}
OUT="$ROOT/dist"
ARCHIVE="$OUT/WhisperMax.xcarchive"
SITE="$ROOT/docs"

echo "Building WhisperMax $VERSION ($BUILD_NUMBER)"
xcodegen generate --quiet
rm -rf "$ARCHIVE" "$OUT/devid" "$OUT/notarized"
mkdir -p "$OUT"
xcodebuild archive -project WhisperMax.xcodeproj -scheme WhisperMaxApp -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" -allowProvisioningUpdates \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" > "$OUT/archive-app.log" 2>&1 \
  || { tail -30 "$OUT/archive-app.log"; exit 1; }

# Signs with Developer ID and uploads to Apple's notary service.
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist scripts/ExportDeveloperID.plist \
  -exportPath "$OUT/devid" -allowProvisioningUpdates > "$OUT/export-devid.log" 2>&1 \
  || { tail -30 "$OUT/export-devid.log"; exit 1; }

echo "Waiting for Apple to notarize it (usually under a minute)..."
for _ in $(seq 1 60); do
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$OUT/notarized" > "$OUT/notarized.log" 2>&1; then
    break
  fi
  sleep 15
done
APP="$OUT/notarized/WhisperMax.app"
[ -d "$APP" ] || { echo "Notarization did not finish in time"; tail -20 "$OUT/notarized.log"; exit 1; }
spctl -a -t exec "$APP"
xcrun stapler validate "$APP" >/dev/null

ZIP="$OUT/WhisperMax.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

cp scripts/install.sh "$SITE/install.sh"
SIZE=$(stat -f%z "$ZIP")
cat > "$SITE/version.json" <<JSON
{
  "version": "$VERSION",
  "build": "$BUILD_NUMBER",
  "url": "https://github.com/maxko87/whispermax/releases/download/v$VERSION/WhisperMax.zip",
  "size": $SIZE,
  "minimumSystemVersion": "14.0"
}
JSON

echo "Built and notarized $APP"
echo "Zip: $ZIP ($(du -h "$ZIP" | cut -f1))"
echo "Updated $SITE/version.json. Next: gh release create v$VERSION \"$ZIP\" --title \"WhisperMax $VERSION\", then commit and push."
