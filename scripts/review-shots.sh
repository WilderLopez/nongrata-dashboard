#!/bin/sh
# Copyright (c) 2026 Wilder Lopez. MIT License.
#
# Screenshots for a design review: every screen the sample data reaches, on an iPhone and an
# iPad Simulator and on this Mac, in English and Spanish, light and dark, and with large text.
# Nothing is sent anywhere: the app runs on its sample data (DEBUG launch arguments).
#
#   scripts/review-shots.sh [iphone] [ipad] [mac]      # all three by default
#
# Output: $OUT (build/review by default, which git ignores) as
# <device>/<language>-<variant>/<screen>.png, scaled down to $SIZE pixels on the long side so a
# set is quick to look through. SCREENS="home bans" limits the screens.
# Needs a Debug build of both platforms (`make build`). With `axe` installed, the iPhone set also
# opens the Ban sheet and the details of a banned device and of a lone ban.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
out=${OUT:-build/review}
products=build/DerivedData/Build/Products
iphone=${IPHONE:-iPhone 17 Pro Max}
ipad=${IPAD:-iPad Pro 13-inch (M5)}
wait=${WAIT:-4}
size=${SIZE:-1600}
screens=${SCREENS:-welcome home bans activity identifier device settings devices pairing}

sim_app="$products/Debug-iphonesimulator/NonGrataDashboard.app"
mac_app="$products/Debug/NonGrataDashboard.app"

# The launch arguments of one screen.
screen_args() {
  case "$1" in
    welcome) echo "" ;;
    home) echo "-NonGrataDemo YES" ;;
    pairing) echo "-NonGrataDemoPairing YES" ;;
    *) echo "-NonGrataDemo YES -NonGrataDemoSection $1" ;;
  esac
}

udid_of() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
name = sys.argv[1]
for devices in json.load(sys.stdin)["devices"].values():
    for d in devices:
        if d["name"] == name:
            print(d["udid"]); sys.exit(0)
sys.exit("review-shots: no Simulator named " + name)' "$1"
}

# sim_shot <udid> <file>. A screen that has not drawn yet is a small, nearly empty image: wait
# and take it again.
sim_shot() {
  xcrun simctl io "$1" screenshot "$2" >/dev/null 2>&1
  if [ "$(wc -c < "$2")" -lt 60000 ]; then
    sleep "$wait"
    xcrun simctl io "$1" screenshot "$2" >/dev/null 2>&1
  fi
  sips -Z "$size" "$2" >/dev/null 2>&1
}

# sim_set <udid> <dir> <language>: one screenshot per screen.
sim_set() {
  mkdir -p "$2"
  for screen in $screens; do
    xcrun simctl terminate "$1" "$bundle" >/dev/null 2>&1 || true
    # shellcheck disable=SC2046
    xcrun simctl launch "$1" "$bundle" -AppleLanguages "($3)" $(screen_args "$screen") >/dev/null
    sleep "$wait"
    sim_shot "$1" "$2/$screen.png"
  done
  echo "review-shots: $2"
}

# The centre of the first button whose accessibility label matches, as "x y".
button_at() {
  axe describe-ui --udid "$1" 2>/dev/null | python3 -c '
import json, re, sys
pattern = re.compile(sys.argv[1])
def walk(node):
    if isinstance(node, list):
        for n in node: walk(n)
        return
    label, frame = node.get("AXLabel") or "", node.get("frame")
    if node.get("type") == "Button" and frame and pattern.search(label):
        print(round(frame["x"] + frame["width"] / 2), round(frame["y"] + frame["height"] / 2)); sys.exit(0)
    walk(node.get("children", []))
walk(json.load(sys.stdin))
sys.exit(1)' "$2"
}

# sim_tapped <udid> <dir> <name> <label pattern>: the Banned list, one tap, one screenshot.
sim_tapped() {
  xcrun simctl terminate "$1" "$bundle" >/dev/null 2>&1 || true
  xcrun simctl launch "$1" "$bundle" -AppleLanguages "(en)" -NonGrataDemo YES -NonGrataDemoSection bans >/dev/null
  sleep "$wait"
  if point=$(button_at "$1" "$4"); then
    # shellcheck disable=SC2086
    set -- "$1" "$2" "$3" $point
    axe tap -x "$4" -y "$5" --udid "$1" >/dev/null 2>&1
    sleep 2
    sim_shot "$1" "$2/$3.png"
  else
    echo "review-shots: nothing to tap for $3"
  fi
}

simulator() {
  [ -d "$sim_app" ] || { echo "review-shots: no Simulator build; run make build" >&2; exit 1; }
  bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$sim_app/Info.plist")
  udid=$(udid_of "$2")
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$udid" >/dev/null 2>&1
  xcrun simctl install "$udid" "$sim_app"
  xcrun simctl ui "$udid" appearance light
  xcrun simctl ui "$udid" content_size large >/dev/null 2>&1 || true
  sim_set "$udid" "$out/$1/en-light" en
  sim_set "$udid" "$out/$1/es-light" es
  if [ "$1" = iphone ]; then
    if command -v axe >/dev/null 2>&1; then
      sim_tapped "$udid" "$out/$1/en-light" ban-sheet '^Ban$'
      sim_tapped "$udid" "$out/$1/en-light" banned-device 'Support code .*(Install|idfv)'
      sim_tapped "$udid" "$out/$1/en-light" banned-identifier '^User ID,'
    fi
    xcrun simctl ui "$udid" appearance dark
    sim_set "$udid" "$out/$1/en-dark" en
    xcrun simctl ui "$udid" appearance light
    xcrun simctl ui "$udid" content_size accessibility-large
    sim_set "$udid" "$out/$1/es-large-text" es
    xcrun simctl ui "$udid" content_size large
  fi
  xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
}

# mac_set <dir> <language> [extra launch arguments]: the app's window, one screen at a time.
mac_set() {
  dir=$1; language=$2; shift 2
  mkdir -p "$dir"
  for screen in $screens; do
    # The welcome screen would list the Workers really paired on this Mac.
    [ "$screen" = welcome ] && continue
    # Through `open`: run as a bare binary, the app's single window never comes on screen.
    # shellcheck disable=SC2046
    open -n "$mac_app" --args -AppleLanguages "($language)" $(screen_args "$screen") "$@"
    sleep "$wait"
    pid=$(pgrep -n -f "$mac_app/Contents/MacOS" || true)
    window=$([ -n "$pid" ] && "$out/.window-id" "$pid" || true)
    if [ -z "$window" ]; then
      sleep "$wait"
      pid=$(pgrep -n -f "$mac_app/Contents/MacOS" || true)
      window=$([ -n "$pid" ] && "$out/.window-id" "$pid" || true)
    fi
    if [ -n "$window" ]; then
      screencapture -x -o -l "$window" "$dir/$screen.png"
      sips -Z "$size" "$dir/$screen.png" >/dev/null 2>&1
    else
      echo "review-shots: no window for $screen"
    fi
    pkill -f "$mac_app/Contents/MacOS" >/dev/null 2>&1 || true
    sleep 1
  done
  echo "review-shots: $dir"
}

mac() {
  [ -d "$mac_app" ] || { echo "review-shots: no macOS build; run make build" >&2; exit 1; }
  mkdir -p "$out"
  cat > "$out/.window-id.swift" <<'EOF'
import CoreGraphics
import Foundation
let pid = Int32(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for window in list where (window[kCGWindowOwnerPID as String] as? Int32) == pid && (window[kCGWindowLayer as String] as? Int) == 0 {
    print(window[kCGWindowNumber as String] as? Int ?? 0)
    break
}
EOF
  swiftc -O "$out/.window-id.swift" -o "$out/.window-id"
  # An instance already open would answer for the new one.
  pkill -f "$mac_app/Contents/MacOS" >/dev/null 2>&1 || true
  mac_set "$out/mac/en-light" en -NSRequiresAquaSystemAppearance YES
  mac_set "$out/mac/es-light" es -NSRequiresAquaSystemAppearance YES
  mac_set "$out/mac/en-system" en
}

[ $# -gt 0 ] || set -- iphone ipad mac
for target in "$@"; do
  case "$target" in
    iphone) simulator iphone "$iphone" ;;
    ipad) simulator ipad "$ipad" ;;
    mac) mac ;;
    *) echo "review-shots: unknown target $target (iphone, ipad, mac)" >&2; exit 1 ;;
  esac
done
