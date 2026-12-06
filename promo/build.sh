#!/bin/bash
# Builds a MoShot video (1080p60, one to two minutes to render).
#
#   ./build.sh          the intro video            -> out/MoShot-intro.mp4       (index.html)
#   ./build.sh shot     the 0.2 screenshot video   -> out/MoShot-screenshot.mp4  (shot.html)
#   ./build.sh full     both, as one introduction  -> out/MoShot-full.mp4        (full.html, 84 s)
#   ./build.sh long     scrolling screenshots and text recognition -> out/MoShot-long.mp4 (long.html)
#
# Needs Google Chrome, Node, ffmpeg and Python 3 with numpy. Open the page in a browser to
# preview the animation; the soundtrack is synthesized by music.py.
set -euo pipefail
cd "$(dirname "$0")"

case "${1:-intro}" in
    intro) export PAGE=index.html OUT=out; FINAL=out/MoShot-intro.mp4 ;;
    shot)  export PAGE=shot.html OUT=out/shot; FINAL=out/MoShot-screenshot.mp4 ;;
    full)  export PAGE=full.html OUT=out/full; FINAL=out/MoShot-full.mp4 ;;
    long)  export PAGE=long.html OUT=out/long; FINAL=out/MoShot-long.mp4 ;;
    *) echo "usage: $0 [intro|shot|full|long]" >&2; exit 1 ;;
esac

[[ -d node_modules ]] || npm install --no-fund --no-audit
node render.mjs          # frames -> $OUT/video.mp4, sound-effect cue list -> $OUT/cues.json
python3 music.py         # $OUT/music.wav
ffmpeg -y -loglevel error -i "$OUT/video.mp4" -i "$OUT/music.wav" \
    -c:v copy -c:a aac -b:a 192k -shortest -movflags +faststart "$FINAL"
echo "done: $(pwd)/$FINAL"
