#!/bin/bash
# nested_check.sh PLUGIN.so [--from OLD.so] [--config omarchy.lua] [--out DIR] [--bench]
# Runs a private nested Hyprland (own runtime dir, hidden workspace of the current session), optionally swaps
# OLD.so -> PLUGIN.so, opens and closes the overview, takes screenshots and fails if the compositor dies or
# the overview does not open. --bench adds frame timing on a virtual 3024x1964@120 output.
# Complements maintenance/bin/plugin-smoke.sh where weston is not available (e.g. Arch Linux ARM).
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
so=$(readlink -f "$1"); shift
old="" config="" out=$(mktemp -d "${TMPDIR:-/tmp}/hymission-nested.XXXXXX") bench=0
while [ $# -gt 0 ]; do case $1 in
  --from) old=$(readlink -f "$2"); shift 2 ;;
  --config) config=$(readlink -f "$2"); shift 2 ;;
  --out) mkdir -p "$2"; out=$(readlink -f "$2"); shift 2 ;;
  --bench) bench=1; shift ;;
  *) echo "unknown option $1" >&2; exit 2 ;;
esac; done
[ -n "${WAYLAND_DISPLAY:-}" ] || { echo "needs a running Wayland session" >&2; exit 2; }
parent=$XDG_RUNTIME_DIR/${WAYLAND_DISPLAY##*/}
run=$(mktemp -d "$XDG_RUNTIME_DIR/hn.XXXX") # short: Hyprland refuses socket paths over 107 bytes
printf 'hl.config({ misc = { disable_hyprland_logo = true }, xwayland = { enabled = false }, decoration = { rounding = 12 } })\nhl.monitor({ output = "HEADLESS-2", mode = "3024x1964@120", position = "0x0", scale = 2 })\nhl.monitor({ output = "WAYLAND-1", disabled = true })\n' > "$run/hyprland.lua"
cat > "$run/start" <<EOF
#!/bin/sh
unset DISPLAY HYPRLAND_INSTANCE_SIGNATURE
export XDG_RUNTIME_DIR='$run' WAYLAND_DISPLAY='$parent' XDG_CACHE_HOME='$run/cache' HYPRLAND_NO_SD_NOTIFY=1 HYPRLAND_NO_SD_VARS=1
echo \$\$ > '$run/pid'
exec Hyprland -c '$run/hyprland.lua' > '$out/hyprland.log' 2>&1
EOF
chmod +x "$run/start"; mkdir -p "$run/cache"
# A Hyprland parent can keep the window out of the way; elsewhere it is a normal window.
hyprctl eval "hl.exec_cmd('$run/start', { workspace = 'special:hymission-check silent' })" 2>/dev/null | grep -qx ok || "$run/start" &
cleanup() { [ -s "$run/pid" ] && { kill "$(cat "$run/pid")"; sleep 0.5; kill -9 "$(cat "$run/pid")"; } 2>/dev/null; rm -rf -- "$run"; }
trap cleanup EXIT
for _ in $(seq 75); do compgen -G "$run/hypr/*/.socket.sock" >/dev/null && break; sleep 0.2; done
sock=$(compgen -G "$run/hypr/*/.socket.sock") || { echo "FAIL: nested Hyprland did not start"; tail -n 20 "$out/hyprland.log"; exit 1; }
pid=$(cat "$run/pid")
export XDG_RUNTIME_DIR=$run HYPRLAND_INSTANCE_SIGNATURE=$(basename "$(dirname "$sock")")
sleep 1
WAYLAND_DISPLAY=$(basename "$(compgen -G "$run/wayland-*" | grep -v lock | head -n 1)"); export WAYLAND_DISPLAY

fail() { echo "FAIL: $*"; tail -n 20 "$out/hyprland.log"; exit 1; }
alive() { kill -0 "$pid" 2>/dev/null || fail "compositor died: $1"; }
ok() { local r; r=$("${@:2}" 2>&1); alive "$1"; [ "$r" = ok ] || fail "$1: $r"; }
lua() { ok "$1" hyprctl eval "$1"; }
active() { hyprctl hymission-overview-state | jq -r .active; }
open() { lua "hl.plugin.hymission.open(${1:-})"; }
close() { lua "hl.plugin.hymission.close()"; }

ok "create output" hyprctl output create headless HEADLESS-2
sleep 0.5
if [ -n "$old" ]; then
  ok "load old" hyprctl plugin load "$old"
  ok "unload old" hyprctl plugin unload "$old"
fi
ok "load" hyprctl plugin load "$so"
if [ $bench = 1 ]; then
  # shellcheck disable=SC2046
  g++ -std=c++23 -O2 -shared -fPIC -DWLR_USE_UNSTABLE $(pkg-config --cflags hyprland) "$here/frame_bench_plugin.cpp" -lGLESv2 -o "$run/bench.so" || fail "bench plugin build"
  ok "load bench" hyprctl plugin load "$run/bench.so"
fi
[ -n "$config" ] && lua "dofile('$config')"
term=$(command -v foot || command -v ghostty) || fail "needs foot or ghostty"
case $term in *ghostty) term+=" --cursor-style-blink=false --shell-integration=none" ;; esac
for ws in 1 1 2 3 4 5; do lua "hl.exec_cmd('$term -e sleep 1000', { workspace = '$ws silent' })"; done
for _ in $(seq 50); do [ "$(hyprctl -j clients | jq length)" -ge 6 ] && break; sleep 0.2; done
hyprctl dismissnotify >/dev/null
sleep 1.5
echo "windows: $(hyprctl -j clients | jq length), monitor: $(hyprctl -j monitors | jq -r '.[] | "\(.name) \(.width)x\(.height)@\(.refreshRate)"')"

sample() { [ $bench = 1 ] || { sleep 1; return 0; }; hyprctl frame-bench "${3:-}reset" >/dev/null; sleep "$2"; printf '%-22s %s\n' "$1" "$(hyprctl frame-bench report)"; }
animate() {
  [ $bench = 1 ] && hyprctl frame-bench reset >/dev/null
  for _ in 1 2 3; do open "$2"; sleep 0.45; close; sleep 0.45; done
  [ $bench = 1 ] && printf '%-22s %s\n' "$1" "$(hyprctl frame-bench report)"
  [ "$(active)" = false ] || fail "overview did not close"
}
sample "desktop, idle" 2
for scope in '' '"forceall"'; do
  open "$scope"; sleep 1; [ "$(active)" = true ] || fail "overview did not open: $(hyprctl hymission-overview-state | jq -r .initError)"
  command -v grim >/dev/null && grim -o HEADLESS-2 "$out/overview${scope//\"/-}.png"
  sample "overview $scope idle" 3
  close; sleep 1; [ "$(active)" = false ] || fail "overview did not close"
  animate "open/close $scope" "$scope"
done
lua "hl.exec_cmd('$term -e sh -c \"while :; do date +%N; sleep 0.03; done\"', { workspace = '2 silent' })"; sleep 1.5
open '"forceall"'; sleep 1; sample "overview all, live app" 3; sample " same, waiting for GPU" 2 gpu-
if command -v grim >/dev/null; then
  grim -o HEADLESS-2 "$out/live-1.png"; sleep 0.4; grim -o HEADLESS-2 "$out/live-2.png"
  cmp -s "$out/live-1.png" "$out/live-2.png" && fail "preview of a live window on another workspace is frozen"
fi
close; sleep 1
ok "unload" hyprctl plugin unload "$so"; sleep 0.3; alive unload
echo "PASS ($out)"
