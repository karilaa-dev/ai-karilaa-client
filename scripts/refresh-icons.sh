#!/usr/bin/env bash
# Rebuild the checked-in desktop resources with ImageMagick 7.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
win=platform/windows

# Blood UI uploads straight-alpha RGBA8 pixels, one texture per window.
magick assets/favicon.png -depth 8 rgba:assets/logo.rgba

# Keep the small, rounded favicon and use the full-size source for large tiles.
# Draw the status indicator before scaling so it stays smooth at tray sizes.
for variant in logo logo-busy; do
  dot=()
  if [[ $variant == logo-busy ]]; then
    dot=(-fill black -draw 'circle 384,384 384,256'
         -fill '#4ade80' -draw 'circle 384,384 384,288')
  fi
  magick assets/favicon.png -resize 512x512 "${dot[@]}" \
    \( -clone 0 -resize 16x16 \) \( -clone 0 -resize 20x20 \) \
    \( -clone 0 -resize 24x24 \) \( -clone 0 -resize 32x32 \) \
    \( -clone 0 -resize 40x40 \) \( -clone 0 -resize 48x48 \) \
    \( -clone 0 -resize 64x64 \) -delete 0 \
    \( assets/icon-512.png -alpha on "${dot[@]}" -resize 128x128 \) \
    \( assets/icon-512.png -alpha on "${dot[@]}" -resize 256x256 \) \
    -depth 8 -strip "$win/$variant.ico"
done
# Blood only embeds resources inside the current package. The worker and
# tray are separate packages and Git stores the identical bytes once.
cp "$win/logo.ico" assets/logo.ico

# Inno Setup 6 accepts opaque 24-bit BMPs even on versions without PNG support.
# Extend only the background to fill the 164:314 sidebar, keeping the logo square.
magick assets/icon-512.png \
  \( -clone 0 -crop 512x40+0+0 +repage -resize '492x262!' \) \
  \( -clone 0 -crop 512x432+0+40 +repage -resize '492x416!' \) \
  \( -clone 0 -crop 512x40+0+472 +repage -resize '492x264!' \) \
  -delete 0 -append -alpha off -type TrueColor -depth 8 BMP3:"$win/welcome.bmp"
magick assets/icon-192.png -alpha off -type TrueColor -depth 8 BMP3:"$win/header.bmp"
