#!/bin/bash
# Builds a Release Lume.app, notarizes it, staples it and writes build/Lume-<version>.zip.
# Needs a notarytool keychain profile in NOTARY_PROFILE. Create one with:
#   xcrun notarytool store-credentials <name> --apple-id <id> --team-id <team> --password <app-specific password>
set -euo pipefail
cd "$(dirname "$0")/.."
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool keychain profile (see the comment at the top of this script)}"

CONFIG=Release
xcodegen generate --quiet
xcodebuild -project Lume.xcodeproj -scheme LumeApp -configuration "$CONFIG" \
  -derivedDataPath build -quiet build
APP="build/Build/Products/$CONFIG/Lume.app"

if codesign -d --entitlements - "$APP" 2>&1 | grep -q get-task-allow; then
  echo "error: $APP has com.apple.security.get-task-allow; Apple would reject it" >&2
  exit 1
fi

VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
UPLOAD="build/Lume-upload.zip"
OUT="build/Lume-$VERSION.zip"
rm -f "$UPLOAD" "$OUT"
ditto -c -k --keepParent "$APP" "$UPLOAD"

RESULT=$(xcrun notarytool submit "$UPLOAD" --wait --keychain-profile "$NOTARY_PROFILE" --output-format json)
echo "$RESULT"
STATUS=$(echo "$RESULT" | /usr/bin/plutil -extract status raw -o - -)
if [ "$STATUS" != "Accepted" ]; then
  ID=$(echo "$RESULT" | /usr/bin/plutil -extract id raw -o - -)
  xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE" || true
  echo "error: notarization status is $STATUS" >&2
  exit 1
fi

xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"
ditto -c -k --keepParent "$APP" "$OUT"
rm -f "$UPLOAD"
echo "$OUT"
