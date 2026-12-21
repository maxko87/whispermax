#!/bin/bash
# Installs WhisperMax into /Applications and opens it.
#   curl -fsSL https://whispermax.app/install.sh | bash
set -euo pipefail

if [ "$(uname -m)" != "arm64" ]; then
  echo "WhisperMax needs a Mac with Apple silicon (M1 or newer)." >&2
  exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "Downloading WhisperMax…"
curl -fsSL "https://github.com/maxko87/whispermax/releases/latest/download/WhisperMax.zip" -o "$TMP/WhisperMax.zip"
ditto -x -k "$TMP/WhisperMax.zip" "$TMP"

if pgrep -x WhisperMax >/dev/null; then
  echo "Quitting the running copy…"
  osascript -e 'quit app "WhisperMax"' >/dev/null 2>&1 || pkill -x WhisperMax || true
  sleep 1
fi

rm -rf /Applications/WhisperMax.app
mv "$TMP/WhisperMax.app" /Applications/WhisperMax.app
xattr -dr com.apple.quarantine /Applications/WhisperMax.app 2>/dev/null || true

echo "Installed to /Applications/WhisperMax.app"
open /Applications/WhisperMax.app
