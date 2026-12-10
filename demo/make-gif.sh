#!/bin/bash
# Rend la compo Remotion de chaque langue puis la convertit en GIF 960 px : ../docs/demo-<langue>.gif (≤ 6 Mo).
# Usage : demo/make-gif.sh [en|fr …]   (défaut : en fr). Captures attendues dans public/<langue>/ (demo/capture.sh).
# Requiert ffmpeg et gifsicle (`brew install ffmpeg gifsicle`) : sans gifsicle le GIF dépasse 6 Mo.
set -euo pipefail
cd "$(dirname "$0")"
command -v gifsicle >/dev/null || { echo "gifsicle manquant : brew install gifsicle" >&2; exit 1; }
mkdir -p out ../docs
LANGS=("$@"); [ ${#LANGS[@]} -gt 0 ] || LANGS=(en fr)
for l in "${LANGS[@]}"; do
  case "$l" in en|fr) ;; *) echo "langue inconnue : $l (en|fr)" >&2; exit 1 ;; esac
  [ -f "public/$l/brief-idle.png" ] || { echo "captures manquantes : public/$l/ (demo/capture.sh <données> $l)" >&2; exit 1; }
  npx remotion render src/index.ts "demo-$l" "out/demo-$l.mp4" --codec=h264 --crf=16
  ffmpeg -loglevel error -y -i "out/demo-$l.mp4" \
    -vf "fps=15,scale=960:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
    -loop 0 "out/demo-$l-raw.gif"
  gifsicle -O3 --lossy=40 "out/demo-$l-raw.gif" -o "../docs/demo-$l.gif"
  ls -l "../docs/demo-$l.gif"
done
