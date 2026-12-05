// Quickshell harness for EasybindEditor: the real EasybindBackend Process runs EASYBIND_BIN (bin/easybind, or
// fake-easybind) on a scratch copy of the fixture root. It drives a replace, a recorded move, an unbind
// and a create through EasybindView's own functions, prints "EBT PASS|FAIL <step>" lines, saves renders, quits.
// Run through run.sh, which checks the easybind calls the steps made.
import QtQuick
import Quickshell

ShellRoot {
  id: shell

  readonly property string qml: Quickshell.env("EASYBIND_QML")
  readonly property string shots: Quickshell.env("EASYBIND_SHOTS")
  property var editor: loader.item
  property var view: editor ? editor.view : null
  property int step: 0

  function say(ok, name, detail) {
    console.log("EBT " + (ok ? "PASS " : "FAIL ") + name + (detail ? ": " + detail : ""));
  }
  function find(name, item) {
    if (item.objectName === name)
      return item;
    var kids = item.children || [];
    for (var i = 0; i < kids.length; i++) {
      var hit = find(name, kids[i]);
      if (hit)
        return hit;
    }
    return null;
  }
  function type(text) {
    find("easybindSearch", view).text = text;
  }
  function shot(name) {
    if (shots)
      stage.grabToImage(function (r) {
        r.saveToFile(shots + "/" + name + ".png");
      }, Qt.size(2880, 1620));
  }

  // Each step acts, then the next runs once the editor is idle again (read → plan → apply → read).
  readonly property var steps: [function () {
      var c = editor.contract;
      say(view.loaded && c.schema === "easybind/1", "read", (c.binds || []).length + " binds, schema " + c.schema + (c.error ? ", error " + c.error : ""));
      say(view.model.families.map(function (f) {
        return f.name;
      }).join("|") === "Super|Plain|Command", "families", "");
      shot("easybind-t5-01-read");
      // Replace and move touch different binds, so the move's description is the bind's own, not a
      // re-read of the replace (a fixture root's read is a static snapshot).
      view.focusChord(64, "s");
      view.focusSearch();
      type("color picker");
    }, function () {
      say(view.rows.length > 0 && view.rows[0].action.id === "media.color_picker", "search finds the catalog action", view.rows.length ? view.rows[0].action.id : "no rows");
      view.applyResult(0);
    }, function () {
      say(view.notice === "Toggle scratchpad is now Color Picker.", "replace saved", view.notice);
      shot("easybind-t5-02-replaced");
      view.focusChord(72, "g");
      // The recorded path: EasybindView emits this after a chord is recorded and every key is up.
      view.changeKeyRequested(view.bind, 72, "j", true);
    }, function () {
      say(view.notice.indexOf("moved to Super ⌥ J") > 0, "recorded move saved", view.notice);
      view.focusChord(12, "del");
      view.unbind();
    }, function () {
      say(view.notice.indexOf("is unbound") > 0, "unbind saved", view.notice);
      view.focusChord(72, "y");
      view.focusSearch();
      type("neovim");
    }, function () {
      say(view.rows.length > 0, "search finds neovim", view.rows.length ? view.rows[0].name : "no rows");
      view.applyResult(0);
    }, function () {
      say(view.notice.indexOf("now runs") > 0, "create saved", view.notice);
      shot("easybind-t5-03-created");
    }]

  FloatingWindow {
    implicitWidth: 1440
    implicitHeight: 810
    color: "#0a1713"
    visible: true

    Item {
      id: stage
      width: 1440
      height: 810
      Image {
        anchors.fill: parent
        source: Quickshell.env("EASYBIND_WALL") ? "file://" + Quickshell.env("EASYBIND_WALL") : ""
        fillMode: Image.PreserveAspectCrop
      }
      Loader {
        id: loader
        anchors.fill: parent
        // By file URL: Quickshell's qs: scheme breaks the sibling-type imports of a loaded file.
        source: "file://" + shell.qml + "/EasybindEditor.qml"
        onLoaded: {
          item.bin = Quickshell.env("EASYBIND_BIN");
          item.reload();
        }
      }
    }
  }

  Timer {
    interval: 300
    repeat: true
    running: shell.editor !== null
    property int idle: 0
    onTriggered: {
      if (shell.editor.busy) {
        idle = 0;
        return;
      }
      if (++idle < 2)
        return; // idle across two ticks: the re-read after apply has landed
      idle = 0;
      if (shell.step < shell.steps.length) {
        shell.steps[shell.step++]();
        return;
      }
      console.log("EBT DONE");
      Qt.quit();
    }
  }

  Timer {
    interval: 90000
    running: true
    onTriggered: {
      console.log("EBT FAIL harness: timed out at step " + shell.step);
      Qt.quit();
    }
  }
}
