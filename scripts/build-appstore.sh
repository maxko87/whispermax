#!/bin/bash
# Builds the sandboxed Mac App Store version of WhisperMax and uploads it to App Store Connect.
# After it finishes processing (about 10 to 30 minutes), pick the build on the version page and submit it.
# Needs Xcode signed in to the Apple developer account (Xcode, Settings, Accounts).
# Usage: whispermax/scripts/build-appstore.sh [version]
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)
VERSION=${1:-$(cat VERSION)}
BUILD_NUMBER=${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}
OUT="$ROOT/dist"
ARCHIVE="$OUT/WhisperMaxStore.xcarchive"

echo "Building WhisperMax $VERSION ($BUILD_NUMBER) for the Mac App Store"
xcodegen generate --quiet
rm -rf "$ARCHIVE" "$OUT/appstore"
mkdir -p "$OUT"
xcodebuild archive -project WhisperMax.xcodeproj -scheme WhisperMaxStore -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" -allowProvisioningUpdates \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" > "$OUT/archive-store.log" 2>&1 \
  || { tail -30 "$OUT/archive-store.log"; exit 1; }

xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist scripts/ExportAppStore.plist \
  -exportPath "$OUT/appstore" -allowProvisioningUpdates > "$OUT/export-store.log" 2>&1 \
  || { tail -30 "$OUT/export-store.log"; exit 1; }

echo "Uploaded build $BUILD_NUMBER to App Store Connect."
