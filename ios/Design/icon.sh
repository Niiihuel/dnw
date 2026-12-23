#!/usr/bin/env bash
# Regenera el ícono de la app a partir de icon.svg. Necesita rsvg-convert e ImageMagick.
set -euo pipefail
cd "$(dirname "$0")"
out=../App/Assets.xcassets/AppIcon.appiconset
strokes=$(sed '/id="background"/d' icon.svg)
rsvg-convert -w 1024 icon.svg | magick - -alpha off -strip "$out/light.png"                          # App Store no acepta transparencia
rsvg-convert -w 1024 <<<"$strokes" | magick - -strip "$out/dark.png"                                 # iOS pone su propio fondo oscuro
rsvg-convert -w 1024 <<<"$strokes" | magick - -background black -flatten -colorspace Gray -strip "$out/tinted.png"  # iOS lo tiñe
