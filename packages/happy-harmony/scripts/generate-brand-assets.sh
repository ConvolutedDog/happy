#!/usr/bin/env bash
# Derive Harmony's static artwork from the native Android assets.
set -euo pipefail

project="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
android="$project/../happy-android/app/src/main/res"
entry="$project/entry/src/main/resources"
launcher="$android/mipmap-xxxhdpi"

# An Android adaptive icon's visible viewport is 72 of 108 dp.
magick "$launcher/ic_launcher_background.png" "$launcher/ic_launcher_foreground.png" \
  -compose over -composite -gravity center -crop 288x288+0+0 +repage \
  -strip "PNG32:$project/AppScope/resources/base/media/happy.png"
magick "$project/AppScope/resources/base/media/happy.png" "PNG32:$entry/base/media/happy.png"

mkdir -p "$entry/dark/media"
magick "$android/drawable-nodpi/logo_black.png" -trim +repage -resize 384x384 \
  -strip "PNG32:$entry/base/media/happy_wordmark.png"
magick "$entry/base/media/happy_wordmark.png" -channel RGB -negate +channel \
  -strip "PNG32:$entry/dark/media/happy_wordmark.png"
