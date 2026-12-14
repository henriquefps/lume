#!/bin/bash
# Builds Lume.app with Xcode (signed, so the camera permission sticks) and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
xcodebuild -project Lume.xcodeproj -scheme LumeApp -configuration "${CONFIG:-Release}" \
  -derivedDataPath build -quiet build
APP="build/Build/Products/${CONFIG:-Release}/Lume.app"
pkill -x Lume || true
open "$APP"
echo "$APP"
