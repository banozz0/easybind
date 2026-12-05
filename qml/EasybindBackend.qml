import QtQuick
import Quickshell.Io

// The QML side of easybind's one seam, `bin/easybind <verb> --json`: one call at a time, the op on stdin (never argv,
// which every local account can read), JSON back. Never hyprctl, never a file write from here.
Item {
  id: backend

  // Path to bin/easybind. EasybindEditor sets it; a harness may point it at a stand-in.
  property string bin: ""
  // read, actions, validate and plan may be killed when they hang; apply never is (it may be mid-write
  // or mid-restore), so it gets a long allowance and the editor re-reads afterwards either way.
  property int timeoutMs: 15000
  property int applyTimeoutMs: 120000
  readonly property bool busy: current !== null || queue.length > 0

  property var queue: []
  property var current: null
  property string outText: ""
  property bool outDone: false
  property int exitCode: -1
  property bool killed: false

  // done(result): result is the parsed JSON, or {error} when easybind failed, timed out or printed no JSON.
  function call(verb, args, stdinJson, done) {
    queue = queue.concat([
      {
        verb: verb,
        args: args || [],
        stdin: stdinJson === undefined ? null : JSON.stringify(stdinJson),
        done: done
      }
    ]);
    pump();
  }

  function pump() {
    if (current || !queue.length)
      return;
    current = queue[0];
    queue = queue.slice(1);
    outText = "";
    outDone = false;
    exitCode = -1;
    killed = false;
    proc.stdinEnabled = true;
    proc.command = [bin, current.verb].concat(current.args).concat(["--json"]);
    proc.running = true;
    watchdog.interval = current.verb === "apply" ? applyTimeoutMs : timeoutMs;
    watchdog.restart();
  }

  function settle() {
    // A killed call ends on its own exit, so a late exit is never credited to the next call.
    if (current && killed && exitCode >= 0) {
      finish({
        error: "easybind " + current.verb + " did not answer in " + Math.round(watchdog.interval / 1000) + " s"
      });
      return;
    }
    // Otherwise wait for both the exit and the end of stdout: either can arrive first.
    if (!current || exitCode < 0 || !outDone)
      return;
    var r;
    try {
      r = JSON.parse(outText);
    } catch (e) {
      r = {
        error: "easybind " + current.verb + " exited " + exitCode + " without JSON"
      };
    }
    if (exitCode !== 0 && r && !r.error && r.applied === undefined)
      r.error = "easybind " + current.verb + " exited " + exitCode;
    finish(r);
  }

  function finish(r) {
    var c = current;
    current = null;
    outText = ""; // a read is ~110 KB; keep none of it past its callback
    watchdog.stop();
    if (c && c.done)
      c.done(r);
    Qt.callLater(pump);
  }

  Process {
    id: proc
    onStarted: {
      if (backend.current && backend.current.stdin !== null)
        write(backend.current.stdin + "\n");
      stdinEnabled = false; // close stdin: easybind reads the op to EOF
    }
    stdout: StdioCollector {
      onStreamFinished: {
        backend.outText = text;
        backend.outDone = true;
        backend.settle();
      }
    }
    onExited: function (code, status) {
      backend.exitCode = code;
      backend.settle();
    }
  }

  Timer {
    id: watchdog
    onTriggered: {
      if (!backend.current || backend.current.verb === "apply")
        return;
      backend.killed = true;
      proc.running = false;
    }
  }
}
