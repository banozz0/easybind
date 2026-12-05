#!/bin/sh
# easybind-open.sh — the opener bind (easybind's block in ~/.config/hypr/bindings.lua): open easybind, or toggle
# the running one. easybind runs standalone as `quickshell -p <this checkout's qml dir>` and writes nothing itself,
# so this launcher keeps $XDG_RUNTIME_DIR/easybind/easybind.pid, the file easybind-emergency.sh reads to release a
# hung easybind.
qml=$(cd "$(dirname "$0")/../qml" && pwd -P) || exit 1
dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/easybind"
pid=$(head -n 1 "$dir/easybind.pid" 2>/dev/null | head -c 32)
case "$pid" in
  ''|*[!0-9]*) ;;
  *) if [ -r "/proc/$pid/cmdline" ] && tr '\0' ' ' < "/proc/$pid/cmdline" | grep -qxF "quickshell -p $qml "; then
       # an easybind that is still exiting cannot answer: then fall through and start a fresh one
       quickshell ipc --pid "$pid" call easybind toggle >/dev/null 2>&1 && exit 0
     fi ;;
esac
mkdir -p "$dir" && echo $$ > "$dir/easybind.pid"
exec quickshell -p "$qml"   # exec keeps this pid, so the pidfile names easybind itself
