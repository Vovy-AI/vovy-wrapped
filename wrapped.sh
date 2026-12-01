#!/bin/bash
# Vovy "Your Mac Wrapped"
#
#   curl -fsSL https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main/wrapped.sh | bash
#
# Options (after `bash -s --` when piping from curl):
#   --exclude apps,browser,files,system,coding,night   leave categories out (they are never read)
#   --yes        skip the "what to include" question
#   --no-open    don't open the result
#
# Everything is computed on this Mac. Nothing is uploaded. Source: https://github.com/Vovy-AI/vovy-wrapped
set -euo pipefail

BASE="${VW_BASE:-https://raw.githubusercontent.com/Vovy-AI/vovy-wrapped/main}"
OUT="${VW_OUT:-$HOME/vovy-wrapped}"
EXCLUDE="${VW_EXCLUDE:-}"; ASK=1; OPEN=1
while [ $# -gt 0 ]; do
  case "$1" in
    --exclude) EXCLUDE="${2:-}"; ASK=0; shift ;;
    --exclude=*) EXCLUDE="${1#*=}"; ASK=0 ;;
    -y|--yes) ASK=0 ;;
    --no-open) OPEN=0 ;;
    -h|--help) sed -n '2,13p' "${BASH_SOURCE[0]:-/dev/null}" 2>/dev/null || true; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done
[ -n "$EXCLUDE" ] && ASK=0

if [ "$(uname)" != "Darwin" ]; then
  echo "vovy wrapped runs on macOS for now. Windows is coming." >&2; exit 1
fi

b=$'\033[1m'; d=$'\033[2m'; c=$'\033[38;5;39m'; r=$'\033[0m'
echo
echo "  ${c}${b}vovy${r}${b} · your mac wrapped${r}"
echo "  ${d}computed on this mac. nothing is uploaded.${r}"
echo

# --- get the files: local checkout if run from the repo, otherwise from GitHub ---
mkdir -p "$OUT/cards"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
FILES="collect.py picker.html styles/common.js styles/festive.js styles/vovy.png styles/minimal.html styles/desktop-mac.html styles/holo.html"
for f in $FILES; do
  dest="$OUT/$f"; [ "${f%%/*}" = styles ] && dest="$OUT/cards/${f#styles/}"
  if [ -n "$HERE" ] && [ -f "$HERE/$f" ]; then cp "$HERE/$f" "$dest"
  else curl -fsSL "$BASE/$f" -o "$dest" || { echo "could not download $f" >&2; exit 1; }
  fi
done

# --- ask what to leave out ---
if [ "$ASK" = 1 ] && { : </dev/tty; } 2>/dev/null; then
  echo "  ${b}what goes in your wrapped?${r} everything is included unless you leave it out."
  echo "  ${d}left-out categories are never read.${r}"
  echo
  i=0; KEYS=()
  while IFS=$'\t' read -r k desc; do
    i=$((i+1)); KEYS+=("$k")
    printf "   ${c}%d${r}  %-8s ${d}%s${r}\n" "$i" "$k" "$desc"
  done < <(/usr/bin/python3 "$OUT/collect.py" --list)
  echo
  printf "  numbers to leave out (e.g. ${b}2 3${r}), or Enter to include everything: "
  read -r ans </dev/tty || ans=""
  for n in $(echo "$ans" | tr ',' ' '); do
    if [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le "${#KEYS[@]}" ]; then
      EXCLUDE="${EXCLUDE:+$EXCLUDE,}${KEYS[$((n-1))]}"
    fi
  done
  echo
fi

# --- collect ---
echo "  ${b}▸ reading your mac…${r}"
/usr/bin/python3 "$OUT/collect.py" ${EXCLUDE:+--exclude "$EXCLUDE"} > "$OUT/data.json"
{ printf 'window.W='; cat "$OUT/data.json"; printf ';\n'; } > "$OUT/cards/data.js"
cp "$OUT/cards/data.js" "$OUT/data.js"

# --- render the three cards ---
CHROME=""
for app in "Google Chrome" "Google Chrome Canary" "Chromium" "Brave Browser" "Microsoft Edge" "Arc"; do
  for bin in "/Applications/$app.app/Contents/MacOS/$app" "$HOME/Applications/$app.app/Contents/MacOS/$app"; do
    [ -x "$bin" ] && { CHROME="$bin"; break 2; }
  done
done
rm -f "$OUT"/vovy-wrapped-*.png
if [ -n "$CHROME" ]; then
  echo "  ${b}▸ drawing your cards…${r}"
  PROFS=()
  for s in minimal desktop-mac holo; do
    name="${s%-mac}"
    prof="$(mktemp -d -t vovy-wrapped)"; PROFS+=("$prof")
    "$CHROME" --headless=new --disable-gpu --hide-scrollbars --no-first-run --user-data-dir="$prof" \
      --force-device-scale-factor=2 --window-size=1080,1350 --virtual-time-budget=6000 \
      --screenshot="$OUT/vovy-wrapped-$name.png" "file://$OUT/cards/$s.html" >/dev/null 2>&1 &
  done
  wait
  rm -rf "${PROFS[@]}"
else
  echo "  ${d}no Chrome-based browser found, so the cards stay as live pages you can screenshot.${r}"
fi
cp "$OUT/picker.html" "$OUT/index.html"
# put the images in Downloads, ready to share
DL="$HOME/Downloads"; COPIED=0
if [ -d "$DL" ]; then for p in "$OUT"/vovy-wrapped-*.png; do [ -f "$p" ] && cp "$p" "$DL/" && COPIED=$((COPIED+1)); done; fi

echo
echo "  ${b}✓ done.${r} pick the one you like: ${c}$OUT/index.html${r}"
[ "$COPIED" -gt 0 ] && echo "  ${d}your $COPIED cards are also in ~/Downloads${r}"
[ -n "$EXCLUDE" ] && echo "  ${d}left out: $EXCLUDE${r}"
echo "  ${d}the raw numbers are in $OUT/data.json${r}"
echo
[ "$OPEN" = 1 ] && open "$OUT/index.html" || true
