#!/bin/sh
# easybind-emergency.sh — release a hung easybind that holds Hyprland's shortcuts inhibitor.
# Bound with dont_inhibit (in easybind's block in ~/.config/hypr/bindings.lua), so it fires even while every other
# bind is held.
#
# Kills only the pid in $XDG_RUNTIME_DIR/easybind/easybind.pid, and only when that process is easybind's own
# standalone Quickshell instance: argv exactly `quickshell -p <easybind qml dir>` (or `qs -p`, `--path`), where the
# dir resolves to this checkout's qml dir. Never the Omarchy shell (quickshell -p /usr/share/omarchy/shell),
# never another Quickshell config, never by pattern (pkill -f would match this script's own command line).
# Exit: 0 killed or nothing to do (no pidfile, no such process), 1 refused (not easybind).
# Test seams: EASYBIND_PROC (default /proc) and EASYBIND_KILL (default: kill -KILL).
proc="${EASYBIND_PROC:-/proc}"
pidfile="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/easybind/easybind.pid"
qml=$(cd "$(dirname "$0")/../qml" 2>/dev/null && pwd -P) || exit 1

[ -r "$pidfile" ] || exit 0
pid=$(head -n 1 "$pidfile" | head -c 32)    # the first line, exactly: "4242 1" is refused, not read as 42421
case "$pid" in ''|*[!0-9]*) exit 1 ;; esac   # a pidfile holding anything but digits is refused
[ -r "$proc/$pid/cmdline" ] || exit 0         # already gone

# argv, one per line (cmdline is NUL-separated); no globbing, so an argument like `*` stays literal
set -f
set -- $(tr '\0' '\n' < "$proc/$pid/cmdline" | head -n 4 | tr '\n' ' ')
[ "$#" -eq 3 ] || exit 1
case "${1##*/}" in quickshell|qs) ;; *) exit 1 ;; esac
case "$2" in -p|--path) ;; *) exit 1 ;; esac
dir=$3
case "$dir" in /*) ;; *) dir="$(readlink -f "$proc/$pid/cwd" 2>/dev/null)/$dir" ;; esac
dir="${dir%/}"
dir="${dir%/shell.qml}"
real=$(cd "$dir" 2>/dev/null && pwd -P) || exit 1
[ "$real" = "$qml" ] || exit 1                 # the Omarchy shell and any other config end here

${EASYBIND_KILL:-kill -KILL} "$pid"
