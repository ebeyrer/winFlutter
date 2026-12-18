#!/usr/bin/env bash
# Builds the App Store and Google Play images for Win the Year.
#
#   store/build.sh                 capture the app screens, then render every image
#   store/build.sh --skip-capture  render again from the screens in build/store-raw/
#
# Set APP_STORE_ONLY=1 to keep the existing Play assets.
#
# 1. Capture: test/store_shots/store_shots_test.dart renders the real app in demo mode
#    (made-up data, no server, no account) at the store pixel sizes, into build/store-raw/.
# 2. Render: store/template/slides.html lays out the six slides of a set as one strip
#    (one background, one year grid), and headless Chrome shoots one slide at a time.
# 3. Flatten: App Store Connect rejects PNGs with an alpha channel.
# 4. Contact sheet: store/template/contact.html shows every image side by side.
#
# Output (store/screenshots/):
#   iphone-6.9/   1320 x 2868   App Store, iPhone 6.9"
#   ipad-13/      2064 x 2752   App Store, iPad 13"
#   play-phone/   1080 x 1920   Google Play phone (Play allows at most 2:1, so not 1080 x 2400)
#   play-feature-graphic.png    1024 x 500
#   contact-sheet.png
#
# Needs Flutter and Google Chrome (set CHROME to use another Chromium). macOS only:
# the fonts come from /System/Library/Fonts (SF Pro and SF Pro Rounded).
# To change the copy, edit SLIDES in store/template/slides.html and run with --skip-capture.
set -euo pipefail
cd "$(dirname "$0")/.."

CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
RAW="$PWD/build/store-raw"
OUT="store/screenshots"
SLIDES=(1-today 2-close 3-focus 4-share 5-crew 6-progress)

if [[ "${1:-}" != "--skip-capture" ]]; then
  rm -rf "$RAW"
  # UI_AUDIT_OUT makes the shared harness load the real fonts (SF Pro, icons).
  UI_AUDIT_OUT="$RAW" STORE_SHOTS_OUT="$RAW" flutter test test/store_shots
fi
sets=(iphone ipad)
if [[ "${APP_STORE_ONLY:-0}" != 1 ]]; then sets+=(play); fi
for set in "${sets[@]}"; do
  for s in "${SLIDES[@]}"; do
    [[ -f "$RAW/$set/$s.png" ]] || { echo "Missing $RAW/$set/$s.png. Run without --skip-capture." >&2; exit 1; }
  done
done

shoot() { # <width> <height> <url query> <out.png>
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
    --window-size="$1,$2" --allow-file-access-from-files --virtual-time-budget=10000 \
    --screenshot="$PWD/$4" "file://$PWD/store/template/slides.html?$3" >/dev/null 2>&1
}

render_set() { # <set> <width> <height> <folder>
  mkdir -p "$OUT/$4"
  local captured
  captured=$(stat -f %m "$RAW/$1/3-focus.png")
  for i in "${!SLIDES[@]}"; do
    shoot "$2" "$3" "set=$1&slide=$i&captured=$captured" "$OUT/$4/${SLIDES[$i]}.png"
  done
}

render_set iphone 1320 2868 iphone-6.9
render_set ipad 2064 2752 ipad-13
if [[ "${APP_STORE_ONLY:-0}" != 1 ]]; then
  render_set play 1080 1920 play-phone
  shoot 1024 500 "set=feature" "$OUT/play-feature-graphic.png"
  swift store/tools/flatten_png.swift "$OUT"/play-phone/*.png "$OUT"/play-feature-graphic.png
fi
swift store/tools/flatten_png.swift "$OUT"/iphone-6.9/*.png "$OUT"/ipad-13/*.png

# The contact sheet. Its height follows the content, so render tall and let Chrome crop.
"$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=1 \
  --window-size=2400,2150 --allow-file-access-from-files --virtual-time-budget=10000 \
  --screenshot="$PWD/$OUT/contact-sheet.png" "file://$PWD/store/template/contact.html" >/dev/null 2>&1
swift store/tools/flatten_png.swift "$OUT/contact-sheet.png"

echo "Done: $OUT"
