import QtQuick
import "Model.js" as Model

// easybind's editor: EasybindView fed by `easybind read`, every edit sent through `easybind [validate] → plan → apply`, then read
// again. No optimistic update: the board only ever shows what the last read returned.
Item {
  id: editor

  property alias view: easybindView
  // bin/easybind beside this plugin; a harness may point it at a stand-in.
  property alias bin: backend.bin
  readonly property bool busy: backend.busy
  property var contract: ({})

  signal closeRequested

  function reload(then) {
    backend.call("read", [], undefined, function (r) {
      if (!r.error)
        editor.contract = r;
      else if (easybindView.loaded)
        easybindView.notice = "Could not read the binds again: " + r.error;
      else
        editor.contract = {
          error: r.error
        };
      if (then)
        then(r);
    });
  }

  // [validate →] plan → apply what was planned (its sha pins bindings.lua as planned) → read again.
  // validateArgs: a recorded chord is checked by `easybind validate` first. after(): runs once the re-read is in.
  function save(op, done, validateArgs, after) {
    if (validateArgs) {
      easybindView.notice = "Checking " + op.to + "…";
      backend.call("validate", validateArgs, undefined, function (v) {
        if (v.error || !v.ok)
          easybindView.notice = "Cannot use " + op.to + ": " + refusal(v);
        else
          editor.save(op, done, null, after);
      });
      return;
    }
    easybindView.notice = "Checking…";
    backend.call("plan", [], op, function (plan) {
      if (plan.error) {
        easybindView.notice = "Not saved: " + plan.error;
        return;
      }
      easybindView.notice = "Saving…";
      backend.call("apply", plan.sha256 ? ["--expect-sha", plan.sha256] : [], op, function (r) {
        var text = r.error ? "Not saved: " + r.error : !r.applied ? "Not saved: Hyprland reported errors, so bindings.lua was restored. " + (r.errors || []).join("; ") : done;
        editor.reload(function () {
          easybindView.notice = text;
          if (r.applied && after)
            after();
        });
      });
    });
  }

  function refusal(v) {
    if (v.error || v.reason)
      return v.error || v.reason;
    var taken = (v.conflicts || []).map(function (c) {
      return c.description;
    });
    if (taken.length)
      return "taken by " + taken.join(", ");
    return v.shadowed ? "a file loaded after bindings.lua sets it again" : "refused";
  }

  EasybindBackend {
    id: backend
    bin: Qt.resolvedUrl("../bin/easybind").toString().replace(/^file:\/\//, "")
  }

  EasybindView {
    id: easybindView
    anchors.fill: parent
    focus: true
    contract: editor.contract
    busy: backend.busy
    onCloseRequested: editor.closeRequested()
    onReplaceRequested: function (b, a) {
      editor.save(Model.writeRequest("replace", b, 0, "", a), Model.bindName(b) + " is now " + a.name + ".");
    }
    onCreateRequested: function (m, k, a) {
      editor.save(Model.writeRequest("create", null, m, k, a), Model.chordText(m, k) + " now runs " + a.name + ".");
    }
    onUnbindRequested: function (b) {
      editor.save(Model.writeRequest("unbind", b), Model.bindName(b) + " is unbound.");
    }
    onChangeKeyRequested: function (b, m, k, recorded) {
      var op = Model.writeRequest("move", b, m, k);
      editor.save(op, Model.bindName(b) + " moved to " + Model.chordText(m, k) + ".", recorded ? ["--chord", op.to, "--replaces", b.id] : null, function () {
        easybindView.focusChord(m, k);
      });
    }
  }
}
