#!/usr/bin/env bash
# Quickshell harness for EasybindEditor (tests/qs/shell.qml): the real EasybindBackend Process on a scratch copy of the
# fixture root, sealed from the live session (no Hyprland or Wayland in its environment, offscreen Qt).
# Usage: run.sh [shots dir]   (default ~/.local/state/easybind/shots; "" skips renders)
# Default: fake-easybind answers validate/plan/apply and logs each call; this script checks the calls easybind made.
# EASYBIND_REAL_WRITES=1: the real bin/easybind for every verb; also checks the scratch bindings.lua changed.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
qml=$(cd "$here/../.." && pwd)
easybind=$(cd "$qml/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/easybind-qs-XXXXXX")
trap 'rm -rf "$work"' EXIT
cp -a "$easybind/tests/fixtures/root" "$work/root"
export EASYBIND_CONFIG_ROOT=$work/root
[[ $EASYBIND_CONFIG_ROOT == "$work"/* ]] || { echo "refusing: EASYBIND_CONFIG_ROOT is not the scratch copy"; exit 2; }
export EASYBIND_QML=$qml EASYBIND_REAL_BIN=$easybind/bin/easybind EASYBIND_FAKE_LOG=$work/calls.jsonl
export EASYBIND_SHOTS=${1-$HOME/.local/state/easybind/shots}
export EASYBIND_WALL=${EASYBIND_WALL:-}   # an optional wallpaper behind the renders
[[ -f $EASYBIND_WALL ]] || EASYBIND_WALL=
[[ -n $EASYBIND_SHOTS ]] && mkdir -p "$EASYBIND_SHOTS"
if [[ ${EASYBIND_REAL_WRITES:-} == 1 ]]; then export EASYBIND_BIN=$easybind/bin/easybind; else export EASYBIND_BIN=$here/fake-easybind; fi
lua=$work/root/user/.config/hypr/bindings.lua
cp "$lua" "$work/bindings.before.lua"
env -u HYPRLAND_INSTANCE_SIGNATURE -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
  timeout 120 nice quickshell -p "$here" > "$work/out.log" 2>&1 || true
grep -h "EBT " "$work/out.log" | sed 's/^.*EBT /EBT /'
python3 - "$work" <<'PY'
import json, pathlib, sys
work = pathlib.Path(sys.argv[1])
out = (work / "out.log").read_text()
fails = [l for l in out.splitlines() if "EBT FAIL" in l]
if "EBT DONE" not in out:
    fails.append("the harness never reached EBT DONE; log tail:\n" + "\n".join(out.splitlines()[-20:]))
import os
if os.environ.get("EASYBIND_REAL_WRITES") == "1":
    # A fixture root's read comes from its static hyprctl snapshot, so the board cannot show a write;
    # the proof is easybind's managed block in the scratch bindings.lua.
    text = (work / "root/user/.config/hypr/bindings.lua").read_text()
    # Each edit with its own bind's description and action: Super S replaced, Super Alt G moved to J as itself.
    for line in ['o.rebind("SUPER + S", "Color Picker", "pkill hyprpicker || hyprpicker -a"',
                 '"op": "unbind", "chord": "SUPER + ALT + G"',
                 'o.rebind("SUPER + ALT + J", "Move active window out of group", '
                 'hl.dsp.window.move({ out_of_group = true })',
                 '"op": "unbind", "chord": "CTRL + ALT + DELETE"', '"op": "set", "chord": "SUPER + ALT + Y"']:
        hit = line in text
        print("CHECK", "PASS" if hit else "FAIL", "bindings.lua has", line)
        if not hit:
            fails.append("missing " + line)
else:
    calls = [json.loads(l) for l in (work / "calls.jsonl").read_text().splitlines()] if (work / "calls.jsonl").exists() else []
    want = [
        ("plan", None, {"op": "set", "chord": "SUPER + S", "action": "media.color_picker",
                        "description": "Color Picker", "replaces": "|64|S"}),
        ("apply", ["--expect-sha", "fake-sha", "--json"], "same"),
        ("validate", ["--chord", "SUPER + ALT + J", "--replaces", "|72|G", "--json"], None),
        ("plan", None, {"op": "move", "from": "SUPER + ALT + G", "to": "SUPER + ALT + J"}),
        ("apply", ["--expect-sha", "fake-sha", "--json"], "same"),
        ("plan", None, {"op": "unbind", "chord": "CTRL + ALT + DELETE"}),
        ("apply", ["--expect-sha", "fake-sha", "--json"], "same"),
        ("plan", None, "create"),
        ("apply", ["--expect-sha", "fake-sha", "--json"], "same"),
    ]
    if len(calls) != len(want):
        fails.append(f"{len(calls)} write calls, expected {len(want)}: {[c['verb'] for c in calls]}")
    prev = None
    for i, (c, (verb, args, stdin)) in enumerate(zip(calls, want)):
        ok = c["verb"] == verb and (args is None or c["args"] == args)
        if stdin == "same":
            ok = ok and c["stdin"] == prev
        elif stdin == "create":
            s = c["stdin"] or {}
            ok = ok and s.get("op") == "set" and s.get("chord") == "SUPER + ALT + Y" and "replaces" not in s
        elif stdin is not None:
            ok = ok and c["stdin"] == stdin
        print("CHECK", "PASS" if ok else "FAIL", verb, json.dumps(c["stdin"] or c["args"], ensure_ascii=False))
        if not ok:
            fails.append(f"call {i}: {c}")
        prev = c["stdin"]
print("RESULT", "FAIL" if fails else "PASS", f"({len(fails)} failures)")
for f in fails:
    print("  ", f)
sys.exit(1 if fails else 0)
PY
