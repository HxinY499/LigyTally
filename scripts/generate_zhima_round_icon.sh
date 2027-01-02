#!/usr/bin/env bash
# 从透明芝麻原稿生成应用内预览与 Android 各密度资源。需要 ImageMagick 7。
set -euo pipefail
cd "$(dirname "$0")/.."
src=assets/branding/zhima-round-foreground.png
res=android/app/src/main/res
bg='#FDF4E3'
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# 自适应图标的中央 72/108 是可见区域；将完整方形图稿放入该区域。
magick "$src" -resize 720x720 -gravity center -background none -extent 1080x1080 "$work/adaptive.png"
magick "$src" -background "$bg" -alpha remove -alpha off -resize 512x512 -strip assets/branding/app-icon-zhima_round.png
for entry in mdpi:48:108 hdpi:72:162 xhdpi:96:216 xxhdpi:144:324 xxxhdpi:192:432; do
  IFS=: read -r density legacy foreground <<< "$entry"
  mkdir -p "$res/mipmap-$density"
  magick assets/branding/app-icon-zhima_round.png -resize "${legacy}x${legacy}" -strip "$res/mipmap-$density/ic_launcher_zhima_round.png"
  magick "$work/adaptive.png" -resize "${foreground}x${foreground}" -strip "$res/mipmap-$density/ic_launcher_zhima_round_foreground.png"
done
