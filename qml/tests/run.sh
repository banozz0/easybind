#!/usr/bin/env bash
# Offscreen EasybindView harness: interaction tests plus 2880x1620 renders (a 2880x1620 panel at scale 2).
# Usage: run.sh [shots dir]   (default ~/.local/state/easybind/shots; pass "" to skip renders)
# EASYBIND_DATA picks the contract file (default contract/fixture.json).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
easybind=$(cd "$here/../.." && pwd)
export EASYBIND_SHOTS=${1-$HOME/.local/state/easybind/shots}
export EASYBIND_DATA=${EASYBIND_DATA:-$easybind/contract/fixture.json}
export EASYBIND_WALL=${EASYBIND_WALL:-}   # an optional wallpaper behind the renders
[[ -f $EASYBIND_WALL ]] || EASYBIND_WALL=
[[ -n $EASYBIND_SHOTS ]] && mkdir -p "$EASYBIND_SHOTS"
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software QML_XHR_ALLOW_FILE_READ=1
exec nice /usr/lib/qt6/bin/qmltestrunner -input "$here/tst_easybindview.qml"
