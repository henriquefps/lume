#!/bin/bash
# Rebuilds every Lume icon file from the glyph sources in scripts/:
#   glyph.svg          full glyph (128 box, currentColor), exported from glyph.designer.json
#   glyph-small.svg    simplified glyph for 16-48 px
#   glyph-menubar.svg  menu-bar glyph in an 18 pt box
#
# Needs node and `sharp` in a scratch folder (not a repo dependency), plus the hfps kit:
#   mkdir -p /tmp/hfps-sharp && (cd /tmp/hfps-sharp && npm init -y >/dev/null && npm i sharp)
#   scripts/build-icons.sh            # then open the review sheet it prints
set -euo pipefail
cd "$(dirname "$0")/.."

SHARP_DIR="${SHARP_DIR:-/tmp/hfps-sharp}"
KIT="${HFPS_KIT:-$HOME/.claude/skills/hfps-kit}"
export NODE_PATH="$SHARP_DIR/node_modules"
SHEET="${SHEET:-/tmp/lume-icon-sheet.png}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Kit set: docs/img and the Icon Composer file (keyline report below)"
node "$KIT/repo-assets/assets/build-icons.mjs" scripts/glyph.svg docs/img \
  --small scripts/glyph-small.svg --ios "$WORK/ios" --sheet "$SHEET"
# macOS 26 icon: the kit's AppIcon.icon is "squares: shared", so it covers macOS too.
rm -rf Packaging/AppIcon.icon
cp -R "$WORK/ios/AppIcon.icon" Packaging/AppIcon.icon

echo "==> macOS 14/15 asset catalog and menu-bar template"
node scripts/build-mac-icons.mjs \
  --appiconset Packaging/Assets.xcassets/AppIcon.appiconset \
  --menubar-out Sources/LumeCore/Resources/MenuBar
node scripts/build-mac-icons.mjs --render "${SHEET%.png}-mac-1024.png" --size 1024 --bg '#1e1e1e'

echo "==> Review sheet: $SHEET (open it)"
