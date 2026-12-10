#!/bin/bash
# Refait les captures du GIF de démo à partir des modes --demo des apps (données fictives uniquement).
# Usage : demo/capture.sh <dossier-données-démo> [langue=en]
#   Le dossier est généré par `bun scripts/demo-data.ts <dossier>` puis
#   `"Usage Claude" --usage 7` et `Brief --import` avec les mêmes variables.
# Prérequis : apps Release buildées dans build/dd/Build/Products/Release, permission Enregistrement d'écran.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
D="${1:?usage: demo/capture.sh <dossier-données-démo>}"
D="$(cd "$D" && pwd)"
LANG_ID="${2:-en}"
case "$LANG_ID" in
  en) LOC=(-AppleLanguages "(en)" -AppleLocale en_US) ;;
  fr) LOC=(-AppleLanguages "(fr)" -AppleLocale fr_FR) ;;
  *) echo "langue inconnue : $LANG_ID (en|fr)"; exit 1 ;;
esac
export CLAUDE_CONFIG_DIR="$D/claude" USAGE_DATA_DIR="$D/usage" BRIEF_DATA_DIR="$D/brief"

R="$REPO/build/dd/Build/Products/Release"
B="$R/Brief.app/Contents/MacOS/Brief"
U="$R/Usage Claude.app/Contents/MacOS/Usage Claude"
OUT="$HERE/public/$LANG_ID"
PAD=28   # marge en points autour du panneau (ombre)
BGCOLOR="0.051,0.063,0.090"   # #0d1017, identique à tokens.ts (bg)
mkdir -p "$OUT"
WORK="$(mktemp -d)"
BGPID=""; APID=""
cleanup() { [ -n "$APID" ] && kill "$APID" 2>/dev/null || true; [ -n "$BGPID" ] && kill "$BGPID" 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT

# Fond neutre plein écran (les panneaux sont translucides : rien d'autre ne doit transparaître).
cat > "$WORK/bg.swift" <<'SWIFT'
import AppKit
let c = CommandLine.arguments[1].split(separator: ",").map { CGFloat(Double($0)!) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let s = NSScreen.main!
let w = NSWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)  // au-dessus de toute fenêtre normale, sous les démos (.floating)
w.isOpaque = true; w.hasShadow = false
w.backgroundColor = NSColor(red: c[0], green: c[1], blue: c[2], alpha: 1)
w.setFrame(s.frame, display: true)
w.orderFrontRegardless()
app.run()
SWIFT
swiftc -O "$WORK/bg.swift" -o "$WORK/bg"
"$WORK/bg" "$BGCOLOR" & BGPID=$!
sleep 1.5

# shot <nom> <binaire> <args…> : lance le mode démo, lit RECT, capture avec marge, tue le process.
shot() {
  local name="$1"; shift
  "$@" "${LOC[@]}" > "$WORK/log" 2>&1 & APID=$!
  sleep 2
  local rect; rect="$(grep -Eo '(BRIEF|USAGE)_RECT=[0-9,.-]+' "$WORK/log" | tail -1 | cut -d= -f2)"
  [ -n "$rect" ] || { echo "RECT introuvable pour $name"; cat "$WORK/log"; exit 1; }
  IFS=, read -r x y w h <<< "$rect"
  screencapture -x -R "$((x - PAD)),$((y - PAD)),$((w + 2 * PAD)),$((h + 2 * PAD))" "$OUT/$name.png"
  kill "$APID" 2>/dev/null || true; wait "$APID" 2>/dev/null || true; APID=""
  echo "$name  $rect"
}

# Brief : --at x,y = coin haut-gauche, y mesuré depuis le bas de l'écran (1080 pt de haut).
for m in idle thinking result library; do shot "brief-$m" "$B" --demo "$m" --at 400,820; done
# Usage Claude : widget large et fenêtre Analyse.
shot usage-widget "$U" --demo-widget large --period week --at 300,250
for t in overview sessions projects; do shot "usage-$t" "$U" --demo-analysis "$t" --period quarter --at 200,150; done
