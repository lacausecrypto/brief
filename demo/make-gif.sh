#!/bin/bash
# Rend la compo Remotion puis la convertit en GIF 960 px dans ../docs/demo.gif (≤ 6 Mo).
# Requiert ffmpeg et gifsicle (`brew install ffmpeg gifsicle`) : sans gifsicle le GIF dépasse 6 Mo.
set -euo pipefail
cd "$(dirname "$0")"
command -v gifsicle >/dev/null || { echo "gifsicle manquant : brew install gifsicle" >&2; exit 1; }
mkdir -p out ../docs
npx remotion render src/index.ts demo out/demo.mp4 --codec=h264 --crf=16
ffmpeg -loglevel error -y -i out/demo.mp4 \
  -vf "fps=15,scale=960:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
  -loop 0 out/demo-raw.gif
gifsicle -O3 --lossy=40 out/demo-raw.gif -o ../docs/demo.gif
ls -l ../docs/demo.gif
