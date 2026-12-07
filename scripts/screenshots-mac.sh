#!/bin/bash
# Takes the App Store screenshots of the Mac app (2880 x 1800), using the Debug build's made-up
# scanner and pages (see Scandal/App/ReviewDemo.swift): the window, with its shadow, on a
# backdrop. Needs Screen Recording permission for the terminal.
# Usage: scripts/screenshots-mac.sh <output folder> [screen ...]
set -eo pipefail
out="$1"; shift
screens=("${@:-found ready scanning pages settings}")
app="$PWD/build/Build/Products/Debug/Scandal.app"
size="${WINDOW_SIZE:-1160x740}"
appearance="${APPEARANCE:-light}"
backdrop="${BACKDROP:-}"
tmp=$(mktemp -d)
mkdir -p "$out"

# Prints "number x y width height" for each of the app's windows, backmost first.
cat > "$tmp/windows.swift" <<'SWIFT'
import CoreGraphics
import Foundation
let pid = Int(CommandLine.arguments[1])!
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list.reversed() {
    guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.intValue == pid,
          (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
          let b = w[kCGWindowBounds as String] as? [String: Any] else { continue }
    let n = { (key: String) in (b[key] as? NSNumber)?.intValue ?? 0 }
    print(w[kCGWindowNumber as String]!, n("X"), n("Y"), n("Width"), n("Height"))
}
SWIFT
swiftc -O "$tmp/windows.swift" -o "$tmp/windows"

if [ -z "$backdrop" ]; then
    # A soft gradient, in the app's blue.
    backdrop="$tmp/backdrop.png"
    magick -size 2880x1800 gradient:'#DCE8FB'-'#F4F1EC' "$backdrop"
fi

i=1
for screen in ${screens[@]}; do
    pkill -f "$app/Contents/MacOS/Scandal" 2>/dev/null || true
    while pgrep -f "$app/Contents/MacOS/Scandal" >/dev/null; do sleep 0.1; done
    open -n -a "$app" --args -ReviewDemo "$screen" -ReviewDemoStep list -ReviewDemoWindowSize "$size" \
        -ReviewDemoAppearance "$appearance" -AppleLanguages '(en)' -ApplePersistenceIgnoreState YES
    sleep "${WAIT:-5}"
    pid=$(pgrep -nf "$app/Contents/MacOS/Scandal")
    # Each window (with its shadow) where it is on screen, the group centered on the backdrop.
    # Sheets and Settings are windows of their own.
    # Keep the frontmost main window (the requested size) and the windows that aren't main ones
    # (sheets, Settings); others are leftovers restored from an earlier run.
    w0=${size%x*}; h0=${size#*x}
    # Sheets start inside the main window (and may hang below it); its capture already shows them.
    list=$("$tmp/windows" "$pid" | awk -v w="$w0" -v h="$h0" '{ if ($4 == w && $5 == h) main = $0; else other[++n] = $0 }
        END { if (main == "") exit; print main; split(main, m, " ")
              for (i = 1; i <= n; i++) { split(other[i], o, " ")
                  if (!(o[2] >= m[2] && o[3] >= m[3] && o[2] + o[4] <= m[2] + m[4] && o[3] <= m[3] + m[5])) print other[i] } }')
    read -r minx miny maxx maxy < <(echo "$list" | awk 'NR==1{a=$2;b=$3;c=$2+$4;d=$3+$5} {if($2<a)a=$2; if($3<b)b=$3; if($2+$4>c)c=$2+$4; if($3+$5>d)d=$3+$5} END{print a,b,c,d}')
    cmd=(magick "$backdrop")
    while read -r id x y w h; do
        screencapture -x -l "$id" "$tmp/w$id.png"
        # The capture is 2x, with the shadow around the window (more below it).
        read -r pw ph < <(magick identify -format "%w %h\n" "$tmp/w$id.png")
        shadow_x=$(( (pw - w * 2) / 2 ))
        shadow_top=$(( (ph - h * 2) * 2 / 5 ))
        left=$(( 1440 - (maxx - minx) + (x - minx) * 2 - shadow_x ))
        top=$(( 900 - (maxy - miny) + (y - miny) * 2 - shadow_top ))
        cmd+=("$tmp/w$id.png" -geometry "+$left+$top" -composite)
    done <<< "$list"
    if [ "$(echo "$list" | wc -l)" -eq 1 ]; then
        # One window: centered, shadow and all.
        cmd=(magick "$backdrop" "$tmp/w${list%% *}.png" -gravity center -composite)
    fi
    "${cmd[@]}" -alpha off "$out/$(printf %02d $i)-$screen.png"
    i=$((i+1))
done
pkill -f "$app/Contents/MacOS/Scandal" 2>/dev/null || true
rm -rf "$tmp"
