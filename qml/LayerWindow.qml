import QtQuick
import Quickshell
import Quickshell.Wayland

// easybind's live window: a full-screen layer-shell overlay over the dimmed desktop, keyboard exclusive,
// latched until Esc. It holds the shortcuts inhibitor (contract capture.conditions): on easybind's own window,
// only while `recording`, which EasybindView keeps true until every key pressed during it is up.
// Loaded by URL from shell.qml, so an offscreen harness (no layer-shell backend) never compiles it.
PanelWindow {
  id: win

  property bool recording: false

  anchors {
    top: true
    left: true
    bottom: true
    right: true
  }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "easybind"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

  ShortcutInhibitor {
    window: win
    enabled: win.visible && win.recording
  }
}
