#!/usr/bin/env bash
# Standalone easybind (qml/shell.qml) offscreen: `quickshell -p <easybind qml dir>` with EASYBIND_WINDOW=floating on a scratch
# fixture copy, sealed from the live session. Checks: it loads and reads through bin/easybind (IPC state), IPC
# close exits it, and the backend's easybind-emergency.sh kills a running instance by pidfile and nothing else.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
qml=$(cd "$here/../.." && pwd)
easybind=$(cd "$qml/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/easybind-sa-XXXXXX")
trap 'rm -rf "$work"' EXIT
cp -a "$easybind/tests/fixtures/root" "$work/root"
fails=0
check() { if [[ $1 == 0 ]]; then echo "CHECK PASS $2"; else echo "CHECK FAIL $2"; fails=$((fails + 1)); fi; }

start() {  # start easybind standalone in the background; prints its quickshell pid
  env -u HYPRLAND_INSTANCE_SIGNATURE -u WAYLAND_DISPLAY EASYBIND_WINDOW=floating EASYBIND_CONFIG_ROOT="$work/root" \
    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software nice quickshell -p "$qml" > "$work/out-$1.log" 2>&1 &
  echo $!
}
state() { quickshell ipc --pid "$1" call easybind state 2>/dev/null || true; }
wait_loaded() {  # up to 20 s for the first read
  for _ in $(seq 40); do state "$1" | grep -q '"loaded":true' && return 0; sleep 0.5; done
  return 1
}
gone() { for _ in $(seq 20); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.25; done; return 1; }

pid=$(start a)
wait_loaded "$pid"; check $? "standalone loads and reads through bin/easybind"
s=$(state "$pid"); echo "  state: $s"
echo "$s" | grep -q '"families":\["Super","Plain","Command"\]'; check $? "families Super, Plain, Command"
tr '\0' ' ' < "/proc/$pid/cmdline" | grep -q "quickshell -p .*easybind"; check $? "command line matches easybind-emergency.sh (*quickshell*easybind*)"
quickshell ipc --pid "$pid" call easybind close > /dev/null 2>&1 || true
gone "$pid"; check $? "IPC close exits the process"

pid=$(start b)
wait_loaded "$pid" || true
mkdir -p "$work/run/easybind" && echo "$pid" > "$work/run/easybind/easybind.pid"
XDG_RUNTIME_DIR=$work/run sh "$easybind/backend/easybind-emergency.sh"; check $? "easybind-emergency.sh accepts the standalone pid"
gone "$pid"; check $? "easybind-emergency.sh kills the standalone instance"

grep -hiE "error|failed" "$work"/out-*.log | grep -v "WAYLAND_DISPLAY" | sed 's/^/  log: /' || true
echo "RESULT $([[ $fails == 0 ]] && echo PASS || echo FAIL) ($fails failures)"
exit $((fails > 0))
