// easybind standalone: its own Quickshell process, never inside the Omarchy shell, so
// easybind-emergency.sh can kill a hung easybind by pidfile without touching the bar. Run: `quickshell -p <this dir>`.
// One-shot: it opens on start and exits on close, so nothing stays resident and every open reads afresh.
// IPC (`quickshell ipc --pid <pid> call easybind <fn>`): open, close, toggle, state, showLayer <family id> <layer index>
// (the family switch has no key; showLayer drives it for proofs and launchers).
// Env: EASYBIND_BIN (default <this dir>/../bin/easybind), EASYBIND_CONFIG_ROOT (passed through to easybind: a fixture tree),
// EASYBIND_WINDOW=floating (offscreen harness only: layer-shell has no offscreen backend).
// Theme: the approved Jade Horse palette (EasybindView) and Omarchy's fontconfig alias `monospace`, the one
// `omarchy-font-set` writes; no Omarchy shell singleton is loaded.
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  id: root

  property bool opened: true
  readonly property bool floating: Quickshell.env("EASYBIND_WINDOW") === "floating"
  readonly property var window: loader.item

  function close() {
    editor.view.abortRecord("");
    opened = false;
    Qt.quit();
  }

  EasybindEditor {
    id: editor
    // Parented into whichever window the loader makes.
    parent: root.window ? root.window.contentItem : null
    anchors.fill: parent
    focus: true
    view.fontFamily: "monospace"
    onCloseRequested: root.close()
    Component.onCompleted: {
      // Qt.resolvedUrl does not reach the file system under Quickshell's root loader; shellDir does.
      bin = Quickshell.env("EASYBIND_BIN") || Quickshell.shellDir + "/../bin/easybind";
      reload();
    }
  }

  Loader {
    id: loader
    // By URL: a component naming PanelWindow fails to compile where layer-shell is missing (offscreen).
    source: root.floating ? "FloatingStage.qml" : "LayerWindow.qml"
    onLoaded: {
      item.visible = Qt.binding(function () {
        return root.opened;
      });
      if (!root.floating)
        item.recording = Qt.binding(function () {
          return editor.view.recording;
        });
      editor.view.forceActiveFocus();
    }
  }

  IpcHandler {
    target: "easybind"
    function open(): void {
      root.opened = true;
    }
    function close(): void {
      root.close();
    }
    function toggle(): void {
      root.close();
    }
    function showLayer(family: string, layer: int): void {
      var v = editor.view;
      for (var i = 0; i < v.model.families.length; i++)
        if (v.model.families[i].id === family) {
          v.selectFamily(i);
          v.selectLayer(layer);
        }
    }
    function state(): string {
      var v = editor.view;
      return JSON.stringify({
        opened: root.opened,
        loaded: v.loaded,
        binds: v.model.total,
        onLayers: v.model.binds.length,
        submap: v.model.submapBinds.map(function (b) {
          return b.id;
        }),
        families: v.model.families.map(function (f) {
          return f.name;
        }),
        family: v.family.name,
        layer: v.modmask,
        cursor: v.cursorKey,
        mode: v.mode,
        query: v.query,
        recording: v.recording,
        busy: editor.busy,
        notice: v.notice
      });
    }
  }
}
