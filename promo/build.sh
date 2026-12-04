#!/bin/bash
# Builds the MoShot intro video: out/MoShot-intro.mp4 (1080p60, about a minute to render).
#
# Needs Google Chrome, Node, ffmpeg and Python 3 with numpy. The animation is index.html
# (open it in a browser to preview it), the soundtrack is synthesized by music.py.
set -euo pipefail
cd "$(dirname "$0")"

[[ -d node_modules ]] || npm install --no-fund --no-audit
node render.mjs          # frames -> out/video.mp4, sound-effect cue list -> out/cues.json
python3 music.py         # out/music.wav
ffmpeg -y -loglevel error -i out/video.mp4 -i out/music.wav \
    -c:v copy -c:a aac -b:a 192k -shortest -movflags +faststart out/MoShot-intro.mp4
echo "done: $(pwd)/out/MoShot-intro.mp4"
