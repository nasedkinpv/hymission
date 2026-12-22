#!/bin/bash
# omarchy/plugin must keep the loaded build when the running Hyprland's binary was replaced.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d); pid=
trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null || true; rm -rf -- "$work"' EXIT
id=$(jq -r .id "$repo/manifest.json"); cache=$work/cache/$id
mkdir -p "$work/bin" "$cache/old" "$cache/new"
# The fake compositor is bash holding the "loaded" library mapped; hyprctl only knows its pid.
cp "$(command -v sleep)" "$work/Hyprland"
cp "$(ldd "$work/Hyprland" | awk '/libc\.so/{print $3; exit}')" "$cache/old/libhymission.so"
cp "$cache/old/libhymission.so" "$cache/new/libhymission.so"
LD_PRELOAD=$cache/old/libhymission.so "$work/Hyprland" 60 2>/dev/null & pid=$!
for _ in $(seq 50); do grep -q "$cache/old" "/proc/$pid/maps" 2>/dev/null && break; sleep 0.05; done
cat > "$work/bin/hyprctl" <<EOF
#!/bin/bash
case "\$*" in
  *instances) echo '[{"instance":"test","pid":$pid}]' ;;
  *version) echo '{"commit":"abc"}' ;;
  *) echo "\$*" >> '$work/calls'; echo ok ;;
esac
EOF
chmod +x "$work/bin/hyprctl"
jq -n --arg dir "$cache/new" '{dir: $dir, lib: "libhymission.so", hyprland: "abc", source: "x"}' > "$cache/current.json"
export PATH=$work/bin:$PATH XDG_CACHE_HOME=$work/cache XDG_CONFIG_HOME=$work/config HOME=$work HYPRLAND_INSTANCE_SIGNATURE=test
field() { "$repo/omarchy/plugin" status | jq -r ".$1"; }
expect() { [ "$2" = "$3" ] || { echo "FAIL: $1: expected $3, got $2"; exit 1; }; }

expect "state" "$(field state)" loaded
expect "swap with the same binary" "$(field swap)" true
rm "$work/Hyprland"
expect "restart after the binary was replaced" "$(field restart)" true
expect "swap after the binary was replaced" "$(field swap)" false
"$repo/omarchy/plugin" start >/dev/null
[ ! -e "$work/calls" ] || { echo "FAIL: start touched the working plugin:"; cat "$work/calls"; exit 1; }
rm -rf "$cache/old"; kill "$pid"; wait "$pid" 2>/dev/null || true
cp "$(command -v sleep)" "$work/Hyprland"; "$work/Hyprland" 60 & pid=$!
sed -i "s/\"pid\":[0-9]*/\"pid\":$pid/" "$work/bin/hyprctl"; sleep 0.1
expect "nothing loaded" "$(field state)" ready
rm "$work/Hyprland"
expect "nothing loaded, binary replaced" "$(field state)" restart
echo "PASS: loader keeps the working build when Hyprland was replaced"
