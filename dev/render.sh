#!/bin/bash
# Dev helper: render every style against a data file (e.g. a fixture) without running the collector.
#   dev/render.sh fixtures/mac-designer.json [out-dir]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA="${1:?usage: dev/render.sh data.json [out-dir]}"
OUT="${2:-$HOME/vovy-wrapped-dev/$(basename "$DATA" .json)}"
mkdir -p "$OUT/cards"
cp "$ROOT"/styles/* "$OUT/cards/"
{ printf 'window.W='; cat "$DATA"; printf ';\n'; } > "$OUT/cards/data.js"
cp "$OUT/cards/data.js" "$OUT/data.js"; cp "$ROOT/picker.html" "$OUT/index.html"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
for s in minimal desktop-mac desktop-pc holo; do
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
    --window-size=1080,1350 --virtual-time-budget=6000 \
    --screenshot="$OUT/vovy-wrapped-${s%-mac}.png" "file://$OUT/cards/$s.html" >/dev/null 2>&1
done
echo "$OUT"
