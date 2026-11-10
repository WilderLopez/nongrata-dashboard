#!/bin/sh
# Copyright (c) 2026 Wilder Lopez. MIT License.
#
# Renders App/Icon/AppIcon.svg into the app icon set: a 1024 px full-bleed PNG for iOS, and the
# macOS sizes with the standard rounded shape (an 824 px body centred on the 1024 canvas).
# Needs rsvg-convert (brew install librsvg). Run it after changing the SVG; the PNGs are committed.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/App/Icon/AppIcon.svg"
out="$root/App/NonGrataDashboard/Resources/Assets.xcassets/AppIcon.appiconset"
command -v rsvg-convert > /dev/null || { echo "render-icon: rsvg-convert not found (brew install librsvg)"; exit 1; }

rsvg-convert -w 1024 -h 1024 "$src" -o "$out/AppIcon-iOS.png"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# The macOS variant: the same drawing, scaled to 824 px and clipped to a rounded square.
inner=$(sed -e '1d' -e '$d' "$src")
cat > "$tmp/mac.svg" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
  <defs>
    <clipPath id="macShape"><rect width="1024" height="1024" rx="230"/></clipPath>
    <filter id="macShadow" x="-10%" y="-10%" width="120%" height="130%">
      <feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity=".3"/>
    </filter>
  </defs>
  <g transform="translate(100 100) scale(0.8046875)" filter="url(#macShadow)">
    <g clip-path="url(#macShape)">
$inner
    </g>
  </g>
</svg>
SVG
for size in 16 32 128 256 512; do
  rsvg-convert -w $size -h $size "$tmp/mac.svg" -o "$out/AppIcon-mac-$size.png"
  rsvg-convert -w $((size * 2)) -h $((size * 2)) "$tmp/mac.svg" -o "$out/AppIcon-mac-$size@2x.png"
done
echo "render-icon: wrote $(ls "$out"/*.png | wc -l | tr -d ' ') PNGs"
