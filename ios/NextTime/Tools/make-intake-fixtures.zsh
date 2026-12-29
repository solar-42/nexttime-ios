#!/bin/zsh
# Generate only synthetic, silent fixtures. No user photos or network access.
set -eu
out=${1:?Pass a new directory for the 50 fixtures}
mkdir -- "$out"
for n in {1..25}; do
    color=$(printf '0x%02x%02x%02x' $((n*9)) $((240-n*8)) $((n*5)))
    ffmpeg -v error -nostdin -f lavfi -i "color=c=${color}:s=320x180:r=12:d=0.5" \
        -frames:v 1 "$out/$n.jpg" -an -c:v libx264 -pix_fmt yuv420p \
        -metadata 'date=2026-11-08T00:02:01+0800' "$out/$n.mov"
done
