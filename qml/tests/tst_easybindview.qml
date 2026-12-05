import QtQuick
import QtTest
import "../Model.js" as Model
import ".."

// Offscreen harness for EasybindView at a laptop's logical size (2880x1620 at scale 2 = 1440x810),
// on a contract fixture: contract/fixture.json (stock) or tests/fixtures/root-mod3.json. Run through run.sh: it sets EASYBIND_DATA,
// EASYBIND_WALL and EASYBIND_SHOTS. Edits are applied to a copy of the data here so each render shows the result;
// the real save path (easybind validate/plan/apply) is EasybindEditor's, proven by tests/qs/run.sh.
Item {
  id: stage
  width: 1440
  height: 810

  function env(name) {
    var xhr = new XMLHttpRequest();
    xhr.open("GET", "file:///proc/self/environ", false);
    xhr.send();
    var parts = String(xhr.responseText).split("\u0000");
    for (var i = 0; i < parts.length; i++)
      if (parts[i].indexOf(name + "=") === 0)
        return parts[i].slice(name.length + 1);
    return "";
  }
  function readJson(path) {
    var xhr = new XMLHttpRequest();
    xhr.open("GET", "file://" + path, false);
    xhr.send();
    return JSON.parse(xhr.responseText);
  }

  readonly property string shots: env("EASYBIND_SHOTS")
  readonly property var fixture: readJson(env("EASYBIND_DATA"))

  property int closeCount: 0
  property int unbindCount: 0
  property int replaceCount: 0
  property int createCount: 0
  property int lastCreate: -1
  property int changeCount: 0
  property var lastChange: null

  // Each test edits its own copy of the fixture.
  function fresh() {
    return JSON.parse(JSON.stringify(stage.fixture));
  }
  function editBinds(fn) {
    var d = JSON.parse(JSON.stringify(view.contract));
    fn(d.binds);
    view.contract = d;
  }

  Image {
    anchors.fill: parent
    source: stage.env("EASYBIND_WALL") ? "file://" + stage.env("EASYBIND_WALL") : ""
    fillMode: Image.PreserveAspectCrop
  }

  EasybindView {
    id: view
    anchors.fill: parent
    focus: true
    contract: stage.fresh()
    onCloseRequested: stage.closeCount++
    onUnbindRequested: function (b) {
      stage.unbindCount++;
      stage.editBinds(function (bs) {
        for (var i = 0; i < bs.length; i++)
          if (bs[i].id === b.id) {
            bs.splice(i, 1);
            return;
          }
      });
    }
    onReplaceRequested: function (b, a) {
      stage.replaceCount++;
      stage.editBinds(function (bs) {
        for (var i = 0; i < bs.length; i++)
          if (bs[i].id === b.id) {
            bs[i].action = a;
            bs[i].description = a.name;
          }
      });
    }
    onCreateRequested: function (m, k, a) {
      stage.createCount++;
      stage.lastCreate = m;
    }
    onChangeKeyRequested: function (b, m, k, recorded) {
      stage.changeCount++;
      stage.lastChange = {
        modmask: m,
        keyId: k,
        recorded: recorded
      };
      stage.editBinds(function (bs) {
        for (var i = 0; i < bs.length; i++)
          if (bs[i].id === b.id) {
            bs[i].key = Model.hyprKey(k);
            bs[i].modmask = m;
          }
      });
    }
  }

  TestCase {
    id: t
    name: "EasybindView"
    when: windowShown

    // findChild misses Repeater delegates; walk the visual tree instead.
    function find(name, item) {
      item = item || view;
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
    function search() {
      return find("easybindSearch");
    }

    function shot(name) {
      if (!stage.shots)
        return;
      var saved = false;
      stage.grabToImage(function (r) {
        saved = r.saveToFile(stage.shots + "/" + name + ".png");
      }, Qt.size(2880, 1620));
      tryVerify(function () {
        return saved;
      }, 5000, "saved " + name);
    }

    function clickKey(id) {
      var k = find("easybindKey_" + id);
      verify(k, "key " + id);
      mouseClick(k);
    }
    // Press then release a chord the way a hand does: modifier down, key down, key up, modifier up.
    function chord(key, mods, modKey) {
      if (modKey)
        keyPress(modKey, mods);
      keyPress(key, mods);
      keyRelease(key, mods);
      if (modKey)
        keyRelease(modKey, Qt.NoModifier);
    }

    function init() {
      view.abortRecord("");
      view.contract = stage.fresh();
      view.busy = false;
      view.recordTimeoutMs = 10000;
      view.selectFamily(0);
      view.closePanel();
      view.cursorKey = "esc";
      view.forceActiveFocus();
      stage.closeCount = stage.unbindCount = 0;
      stage.replaceCount = stage.createCount = stage.changeCount = 0;
      stage.lastChange = null;
      wait(30);
    }

    function test_01_layers_follow_the_contract() {
      // Families are whatever modmasks the contract found, Super and Plain first.
      var names = view.model.families.map(function (f) {
        return f.name;
      }).join("|");
      compare(names, stage.fixture.families.map(function (f) {
        return f.name;
      }).join("|"));
      verify(names.indexOf("Super|Plain") === 0, names);
      // D's tab order: base, ⇧, ⌃, ⌥, ⇧⌥, ⌃⌥, ⇧⌃, ⇧⌃⌥.
      compare(view.family.layers.map(function (l) {
        return l.modmask;
      }).join(","), "64,65,68,72,73,76,69,77");
      compare(find("easybindTitle").text, "Super");
      // Counts derived from the binds equal the contract's own layer counts.
      var raw = stage.fixture.families;
      for (var f = 0; f < raw.length; f++)
        for (var l = 0; l < raw[f].layers.length; l++) {
          var mine = view.model.families[f].layers.filter(function (x) {
            return x.modmask === raw[f].layers[l].modmask;
          })[0];
          compare(mine.count, raw[f].layers[l].count, raw[f].name + " " + raw[f].layers[l].modmask);
        }
      // Every bind is counted, submap ones included, so the total equals hyprctl's.
      compare(view.model.total, stage.fixture.binds.length);
      // code:NN binds land on the number row: Super+1 is Switch to workspace 1, keyed code:10.
      var one = Model.bindAt(view.model, 64, "1");
      compare(one.key, "code:10");
      compare(Model.bindName(one), "Switch to workspace 1");
      compare(find("easybindKey_s").label, "Scratch");
      shot("easybind-01-super-board");
    }

    function test_02_click_opens_panel_under_key() {
      clickKey("s");
      compare(view.mode, "panel");
      var p = find("easybindPanel"), k = find("easybindKey_s");
      verify(p.visible);
      compare(find("panelActionName").text, "Toggle scratchpad");
      verify(p.y > k.y + k.height, "panel sits under the key");
      verify(p.x <= k.x && p.x + p.width > k.x + k.width, "panel spans the key");
      shot("easybind-02-panel");
      keyClick(Qt.Key_Slash);
      compare(view.mode, "search");
      verify(search().activeFocus, "/ focuses search");
      shot("easybind-03-panel-search");
    }

    function test_03_arrows_and_enter() {
      keyClick(Qt.Key_Right);
      keyClick(Qt.Key_Right);
      compare(view.cursorKey, "f2");
      keyClick(Qt.Key_Down);
      compare(view.cursorKey, "2");
      keyClick(Qt.Key_Return);
      compare(view.mode, "panel");
      compare(find("panelActionName").text, "Switch to workspace 2");
    }

    function test_04_typing_in_search_never_navigates_or_unbinds() {
      clickKey("s");
      keyClick(Qt.Key_Slash);
      verify(search().activeFocus);
      var before = view.model.binds.length;
      keyClick(Qt.Key_R);
      keyClick(Qt.Key_C);
      keyClick(Qt.Key_Slash);
      keyClick(Qt.Key_Space);
      keyClick(Qt.Key_W);
      compare(search().text, "rc/ w");
      keyClick(Qt.Key_Left);
      keyClick(Qt.Key_Right);
      keyClick(Qt.Key_Up);
      keyClick(Qt.Key_Down);
      keyClick(Qt.Key_Tab);
      keyClick(Qt.Key_Backtab);
      for (var i = 0; i < 9; i++)
        keyClick(Qt.Key_Backspace); // four past empty
      keyClick(Qt.Key_Delete);
      compare(search().text, "");
      compare(view.cursorKey, "s");
      compare(view.mode, "search");
      compare(view.layerIndex, 0);
      compare(stage.unbindCount, 0);
      compare(stage.changeCount, 0);
      verify(!view.recording, "R typed in search never starts recording");
      compare(view.model.binds.length, before);
      verify(Model.bindAt(view.model, 64, "s"), "Super S still bound");
      verify(search().activeFocus, "focus stayed in search");
    }

    function test_05_backspace_on_board_does_nothing() {
      keyClick(Qt.Key_Right);
      keyClick(Qt.Key_Backspace);
      keyClick(Qt.Key_Delete);
      compare(view.mode, "board");
      compare(stage.unbindCount, 0);
    }

    function test_06_esc_closes_panel_then_overlay() {
      clickKey("s");
      keyClick(Qt.Key_Slash);
      keyClick(Qt.Key_A);
      keyClick(Qt.Key_Escape);
      compare(view.mode, "board", "Esc from search closes the panel");
      compare(stage.closeCount, 0);
      keyClick(Qt.Key_Escape);
      compare(stage.closeCount, 1, "second Esc closes the overlay");
      init();
      clickKey("s");
      keyClick(Qt.Key_Escape);
      compare(view.mode, "board");
      compare(stage.closeCount, 0);
      keyClick(Qt.Key_Escape);
      compare(stage.closeCount, 1);
    }

    function test_07_record_unavailable_without_proof() {
      var d = stage.fresh();
      d.captureProven = false;
      view.contract = d;
      clickKey("s");
      keyClick(Qt.Key_R);
      verify(!view.recording);
      verify(find("easybindNotice").text.indexOf("Recording unavailable") === 0);
      verify(find("easybindFoot_record").opacity < 1);
    }

    function test_08_unbind_from_panel() {
      clickKey("s");
      keyClick(Qt.Key_Backspace);
      compare(stage.unbindCount, 1);
      verify(!Model.bindAt(view.model, 64, "s"));
      compare(find("panelActionName").text, "Free key");
      compare(view.family.layers[0].count, stage.fixture.families[0].layers[0].count - 1);
    }

    function test_09_family_switch_and_layers() {
      mouseClick(find("easybindFamily1"));
      compare(find("easybindTitle").text, "Plain");
      shot("easybind-05-plain");
      mouseClick(find("easybindFamily0"));
      keyClick(Qt.Key_Tab);
      compare(find("easybindTitle").text, "Super + Shift");
      keyClick(Qt.Key_Tab, Qt.ShiftModifier);
      compare(view.layerIndex, 0);
      mouseClick(find("easybindTab7"));
      compare(find("easybindTitle").text, "Super + Shift + Ctrl + Alt");
      compare(view.family.layers[7].count, 0);
      shot("easybind-06-empty-layer");
    }

    function test_10_change_key() {
      clickKey("s");
      keyClick(Qt.Key_C);
      compare(view.mode, "move");
      keyClick(Qt.Key_Left); // a: taken
      keyClick(Qt.Key_Return);
      compare(stage.changeCount, 0, "taken key refused");
      verify(view.notice.indexOf("is taken by") > 0);
      keyClick(Qt.Key_Right);
      keyClick(Qt.Key_Right); // d: free
      compare(view.cursorKey, "d");
      shot("easybind-07-change-key");
      keyClick(Qt.Key_Return);
      compare(stage.changeCount, 1);
      compare(stage.lastChange.keyId, "d");
      compare(stage.lastChange.modmask, 64);
      compare(stage.lastChange.recorded, false);
      compare(Model.bindName(Model.bindAt(view.model, 64, "d")), "Toggle scratchpad");
    }

    function test_11_free_key_and_replace() {
      clickKey("y");
      compare(find("panelActionName").text, "Free key");
      shot("easybind-08-free-key");
      keyClick(Qt.Key_Escape);
      clickKey("s");
      keyClick(Qt.Key_Slash);
      keyClick(Qt.Key_W);
      keyClick(Qt.Key_I);
      keyClick(Qt.Key_N);
      keyClick(Qt.Key_Down);
      verify(view.rows.length > 2);
      var pick = view.rows[1].action.name;
      keyClick(Qt.Key_Return);
      compare(stage.replaceCount, 1);
      compare(Model.bindName(Model.bindAt(view.model, 64, "s")), pick);
    }

    function test_12_panel_stays_on_screen_at_bottom_row() {
      clickKey("left");
      keyClick(Qt.Key_Slash);
      keyClick(Qt.Key_W);
      keyClick(Qt.Key_I);
      var p = find("easybindPanel"), k = find("easybindKey_left");
      verify(p.y >= k.y + k.height || p.y + p.height <= k.y, "panel never covers its key");
      verify(p.y + p.height <= stage.height && p.y >= 0, "panel stays on screen vertically");
      verify(p.x + p.width <= stage.width, "panel stays on screen horizontally");
      shot("easybind-09-bottom-row");
    }

    function test_13_mod3_layer_is_an_ordinary_family() {
      var i = view.model.families.map(function (f) {
        return f.id;
      }).indexOf("mod3");
      if (i < 0)
        skip("no Mod3 binds in this fixture");
      mouseClick(find("easybindFamily" + i));
      compare(find("easybindTitle").text, "Mod3");
      compare(view.family.layers.length, 8);
      compare(view.family.layers[0].count, 1);
      compare(view.family.layers[1].count, 1);
      verify(!find("easybindKey_super").lit, "no drawn key is Mod3");
      verify(!find("easybindKey_caps").lit, "Caps is not a modifier here");
      clickKey("c");
      compare(view.mode, "panel");
      compare(find("panelActionName").text, "Copy (Mod3 layer)");
      verify(view.editable, "a Mod3 bind is edited like any other");
      verify(find("easybindSearchBox").visible);
      shot("easybind-10-mod3-layer");
      keyClick(Qt.Key_Escape);
      clickKey("q");
      compare(view.mode, "panel", "a free Mod3 key opens");
      keyClick(Qt.Key_Slash);
      keyClick(Qt.Key_T);
      keyClick(Qt.Key_E);
      keyClick(Qt.Key_R);
      keyClick(Qt.Key_M);
      keyClick(Qt.Key_Return);
      compare(stage.createCount, 1);
      compare(stage.lastCreate, 32);
    }

    function test_14_plain_is_editable_but_bare_keys_are_refused() {
      mouseClick(find("easybindFamily1"));
      clickKey("k");
      compare(view.mode, "panel", "a free Plain key opens");
      keyClick(Qt.Key_Slash);
      keyClick(Qt.Key_T);
      keyClick(Qt.Key_E);
      keyClick(Qt.Key_R);
      keyClick(Qt.Key_M);
      keyClick(Qt.Key_Return);
      compare(stage.createCount, 0, "bare K would swallow typing");
      verify(view.notice.indexOf("would swallow typing") > 0);
      keyClick(Qt.Key_Escape);
      clickKey("f5");
      keyClick(Qt.Key_Slash);
      keyClick(Qt.Key_T);
      keyClick(Qt.Key_E);
      keyClick(Qt.Key_R);
      keyClick(Qt.Key_M);
      keyClick(Qt.Key_Return);
      compare(stage.createCount, 1, "a bare F key may be bound");
    }

    function test_15_record_holds_until_every_key_is_up() {
      clickKey("s");
      keyClick(Qt.Key_R);
      compare(view.mode, "record");
      verify(view.recording);
      verify(find("easybindListening").visible);
      keyPress(Qt.Key_Meta, Qt.MetaModifier); // a bare modifier never records
      verify(!view.recorded);
      keyPress(Qt.Key_Shift, Qt.MetaModifier | Qt.ShiftModifier);
      shot("easybind-11-recording");
      keyPress(Qt.Key_J, Qt.MetaModifier | Qt.ShiftModifier);
      // No modifier flags on the release: QtTest would otherwise release Shift and Super with J.
      keyRelease(Qt.Key_J, Qt.NoModifier);
      verify(view.recorded);
      verify(view.recording, "inhibitor holds while Shift and Super are still down");
      keyRelease(Qt.Key_Shift, Qt.NoModifier);
      verify(view.recording, "still holding: Super is down");
      keyRelease(Qt.Key_Meta, Qt.NoModifier);
      verify(!view.recording, "every key up: recording ends");
      compare(view.mode, "confirm");
      compare(stage.changeCount, 0, "nothing is written before Enter");
      shot("easybind-13-confirm");
      keyClick(Qt.Key_Return);
      compare(stage.changeCount, 1);
      compare(stage.lastChange.modmask, 65);
      compare(stage.lastChange.keyId, "j");
      compare(stage.lastChange.recorded, true);
    }

    function test_16_record_esc_cancels_after_release() {
      clickKey("s");
      keyClick(Qt.Key_R);
      keyPress(Qt.Key_Escape);
      verify(view.recording, "held until Esc is up");
      keyRelease(Qt.Key_Escape);
      verify(!view.recording);
      compare(view.notice, "Recording cancelled.");
      compare(stage.changeCount, 0);
      compare(view.mode, "panel");
    }

    function test_17_record_refusals() {
      // A Mod3 or Mod5 key has no Qt key or modifier, so it arrives as an unknown key: refused, never guessed.
      clickKey("s");
      keyClick(Qt.Key_R);
      keyPress(0x01ffffff);
      verify(!view.recorded, "a bare unnamed key press records nothing");
      keyPress(Qt.Key_C);
      keyRelease(Qt.Key_C);
      keyRelease(0x01ffffff);
      verify(!view.recording);
      verify(view.notice.indexOf("easybind cannot record that modifier") === 0, view.notice);
      // A taken chord names its holder.
      keyClick(Qt.Key_R);
      chord(Qt.Key_A, Qt.MetaModifier, Qt.Key_Meta);
      compare(view.notice, "Super A is taken by Select all.");
      // The opener.
      keyClick(Qt.Key_R);
      chord(Qt.Key_Slash, Qt.MetaModifier, Qt.Key_Meta);
      compare(view.notice, "Super / opens easybind.");
      // A bare printable key.
      keyClick(Qt.Key_R);
      chord(Qt.Key_K, Qt.NoModifier);
      verify(view.notice.indexOf("would swallow typing") > 0, view.notice);
      compare(stage.changeCount, 0);
    }

    function test_18_record_times_out() {
      view.recordTimeoutMs = 1000;
      clickKey("s");
      keyClick(Qt.Key_R);
      verify(view.recording);
      tryVerify(function () {
        return !view.recording;
      }, 3000);
      compare(view.notice, "Recording timed out.");
      compare(stage.changeCount, 0);
    }

    function test_19_busy_blocks_edits() {
      clickKey("s");
      view.busy = true;
      keyClick(Qt.Key_Backspace);
      keyClick(Qt.Key_R);
      keyClick(Qt.Key_C);
      compare(stage.unbindCount, 0);
      verify(!view.recording);
      compare(view.mode, "panel");
    }

    function test_20_write_requests_match_the_easybind_ops() {
      var b = Model.bindAt(view.model, 64, "s");
      compare(JSON.stringify(Model.writeRequest("move", b, 65, "j", null)), JSON.stringify({
        op: "move",
        from: b.chord,
        to: "SUPER + SHIFT + J"
      }));
      compare(JSON.stringify(Model.writeRequest("unbind", b)), JSON.stringify({
        op: "unbind",
        chord: b.chord
      }));
      var color = view.model.actions.filter(function (a) {
        return a.id === "media.color_picker";
      })[0];
      compare(JSON.stringify(Model.writeRequest("replace", b, 0, "", color)), JSON.stringify({
        op: "set",
        chord: b.chord,
        action: "media.color_picker",
        description: color.name,
        replaces: "|64|S"
      }));
      compare(JSON.stringify(Model.writeRequest("create", null, 72, "1", {
        id: "custom",
        name: "Run “ls”",
        command: "ls",
        source: "custom"
      })), JSON.stringify({
        op: "set",
        chord: "SUPER + ALT + code:10",
        action: "custom",
        command: "ls",
        description: "Run “ls”"
      }));
      compare(Model.hyprChord(77, "slash"), "SUPER + CTRL + ALT + SHIFT + code:61");
    }

    function test_21_shadowed_binds_are_read_only() {
      stage.editBinds(function (bs) {
        bs.forEach(function (b) {
          if (b.id === "|64|S") {
            b.source.file = "~/.config/hypr/autostart.lua";
            b.source.editShadowed = true;
          }
        });
      });
      clickKey("s");
      verify(!view.editable);
      verify(find("easybindNotice").text.indexOf("autostart.lua loads after bindings.lua") === 0, find("easybindNotice").text);
      keyClick(Qt.Key_R);
      keyClick(Qt.Key_Backspace);
      verify(!view.recording);
      compare(stage.unbindCount, 0);
      verify(!find("easybindSearchBox").visible);
      shot("easybind-12-shadowed");
      verify(view.opener.text.indexOf("is taken by Monitor scaling up") > 0, view.opener.text); // stock binds Super /
    }

    function test_22_a_chord_with_two_binds_is_read_only() {
      mouseClick(find("easybindFamily1"));
      view.focusChord(8, "tab");
      verify(!view.editable);
      verify(find("easybindNotice").text.indexOf("2 binds share ⌥ tab") === 0, find("easybindNotice").text);
      keyClick(Qt.Key_Backspace);
      compare(stage.unbindCount, 0);
    }

    function test_23_recorded_chord_can_be_cancelled() {
      clickKey("s");
      keyClick(Qt.Key_R);
      keyPress(Qt.Key_Meta, Qt.MetaModifier);
      keyPress(Qt.Key_J, Qt.MetaModifier | Qt.ShiftModifier | Qt.ControlModifier);
      keyRelease(Qt.Key_J, Qt.NoModifier);
      keyRelease(Qt.Key_Shift, Qt.NoModifier);
      keyRelease(Qt.Key_Control, Qt.NoModifier);
      keyRelease(Qt.Key_Meta, Qt.NoModifier);
      compare(view.mode, "confirm");
      keyClick(Qt.Key_Escape);
      compare(view.mode, "panel");
      compare(view.notice, "Recording cancelled.");
      compare(stage.changeCount, 0);
    }

    function test_24_every_bind_is_on_the_board_or_in_other_keys() {
      var shown = 0;
      view.model.families.forEach(function (f) {
        f.layers.forEach(function (l) {
          var onBoard = view.model.byLayer[l.modmask] || {};
          shown += Object.keys(onBoard).length + (view.model.others[l.modmask] || []).length;
        });
      });
      // Doubled chords show once on their key; every other bind has its own key or chip.
      var doubled = Object.keys(view.model.shared).reduce(function (n, k) {
        return n + view.model.shared[k].length - 1;
      }, 0);
      compare(shown + doubled, view.model.total);
      mouseClick(find("easybindFamily1"));
      waitForRendering(view); // the chips' Flow lays out on the next frame
      verify(find("easybindOtherTitle").visible);
      var first = find("easybindOther0");
      verify(first, "an other-keys chip");
      mouseClick(first);
      compare(view.mode, "panel");
      compare(view.cursorKey, "other:0");
      verify(view.bind && !Model.keyIdFor(view.bind.key), "the panel holds an off-board bind");
      shot("easybind-14-other-keys");
      keyClick(Qt.Key_Escape);
      // Keyboard: Down from the bottom row enters the chips, Right walks them, Up leaves.
      view.cursorKey = "space";
      keyClick(Qt.Key_Down);
      compare(view.cursorKey, "other:0");
      keyClick(Qt.Key_Right);
      compare(view.cursorKey, "other:1");
      keyClick(Qt.Key_Up);
      compare(view.cursorKey, "space");
    }

    function test_25_opener_is_read_only() {
      var d = stage.fresh();
      d.binds = d.binds.filter(function (b) {
        return b.id !== "|64|SLASH";
      });
      d.binds.push({
        id: "|64|SLASH",
        modmask: 64,
        key: "SLASH",
        chord: "SUPER + SLASH",
        submap: "",
        family: "super",
        description: "easybind shortcuts",
        action: {
          id: "bind:easybind shortcuts",
          name: "easybind shortcuts",
          command: "/opt/easybind/backend/easybind-open.sh"
        },
        group: "sys",
        source: {
          file: "~/.config/hypr/bindings.lua",
          editable: true
        },
        mouse: false,
        flags: []
      });
      view.contract = d;
      clickKey("slash");
      verify(!view.editable);
      verify(find("easybindNotice").text.indexOf("easybind's own opener") > 0, find("easybindNotice").text);
      keyClick(Qt.Key_Backspace);
      compare(stage.unbindCount, 0);
    }

    function test_26_switching_layer_cancels_a_pending_chord_or_move() {
      clickKey("s");
      keyClick(Qt.Key_R);
      keyPress(Qt.Key_Meta, Qt.MetaModifier);
      keyPress(Qt.Key_J, Qt.MetaModifier | Qt.ShiftModifier | Qt.ControlModifier);
      keyRelease(Qt.Key_J, Qt.NoModifier);
      keyRelease(Qt.Key_Shift, Qt.NoModifier);
      keyRelease(Qt.Key_Control, Qt.NoModifier);
      keyRelease(Qt.Key_Meta, Qt.NoModifier);
      compare(view.mode, "confirm");
      mouseClick(find("easybindTab1"));
      compare(view.mode, "panel", "a tab click cancels the pending chord");
      compare(view.notice, "Recording cancelled.");
      keyClick(Qt.Key_Return);
      compare(stage.changeCount, 0, "Enter after the switch moves nothing");
      // Same for a move started with C.
      init();
      clickKey("s");
      keyClick(Qt.Key_C);
      compare(view.mode, "move");
      mouseClick(find("easybindTab1"));
      compare(view.mode, "panel", "a tab click cancels the move");
      keyClick(Qt.Key_Return);
      compare(stage.changeCount, 0);
      // A pending chord confirmed on its own layer moves the bind it was recorded for.
      init();
      clickKey("s");
      keyClick(Qt.Key_R);
      chord(Qt.Key_J, Qt.MetaModifier | Qt.AltModifier, Qt.Key_Meta);
      keyRelease(Qt.Key_Alt, Qt.NoModifier);
      compare(view.mode, "confirm", view.notice);
      keyClick(Qt.Key_Return);
      compare(stage.changeCount, 1);
      compare(stage.lastChange.modmask, 72);
      verify(!Model.bindAt(view.model, 64, "s"), "Super S itself moved");
    }

    function test_27_an_unbound_chip_closes_its_panel() {
      mouseClick(find("easybindFamily1"));
      waitForRendering(view);
      var before = view.otherBinds.length;
      var first = view.otherBinds[0].id;
      mouseClick(find("easybindOther0"));
      compare(view.bind.id, first);
      keyClick(Qt.Key_Backspace);
      compare(stage.unbindCount, 1);
      compare(view.otherBinds.length, before - 1);
      compare(view.mode, "board", "the chip's panel closes once its bind is gone");
      keyClick(Qt.Key_Backspace);
      compare(stage.unbindCount, 1, "a second Backspace unbinds nothing");
    }
  }
}
