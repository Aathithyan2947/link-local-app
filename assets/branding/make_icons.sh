#!/bin/bash
# Rebuilds the logo PNGs from linklocal_icon.svg (Figma "Frame 46") with headless Chrome:
# assets/branding/*.png and the Android status-bar icon (res/drawable-*/ic_stat_linklocal.png).
# Then regenerate the launcher icons (see flutter_launcher_icons.yaml).
set -euo pipefail
cd "$(dirname "$0")/../.."
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
python3 assets/branding/make_icon_svgs.py assets/branding/linklocal_icon.svg "$TMP" | while read -r name px; do
  "$CHROME" --headless=new --user-data-dir="$TMP/profile" --disable-gpu --hide-scrollbars \
    --default-background-color=00000000 --window-size="$px,$px" --screenshot="$TMP/$name.png" \
    "file://$TMP/$name.svg" >/dev/null 2>&1
  case "$name" in
    ic_stat_linklocal-*) cp "$TMP/$name.png" "android/app/src/main/res/drawable-${name#ic_stat_linklocal-}/ic_stat_linklocal.png" ;;
    *) cp "$TMP/$name.png" "assets/branding/$name.png" ;;
  esac
  echo "made $name ($px px)"
done
