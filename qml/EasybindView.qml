import QtQuick
import "Model.js" as Model

// easybind: every layer of one modifier family on a flat keyboard, a panel under the picked key.
// Pure QtQuick: the contract comes in as `contract`, every edit leaves as a signal. EasybindEditor turns the
// signals into `easybind validate/plan/apply` calls; LayerWindow holds the shortcuts inhibitor while `recording`.
FocusScope {
  id: root

  // `easybind read --json` (contract easybind/1).
  property var contract: ({})
  // Set by EasybindEditor while a easybind call runs: edits wait.
  property bool busy: false
  property int recordTimeoutMs: 10000
  property string fontFamily: "JetBrainsMono Nerd Font"
  property bool scrim: true
  // The Jade Horse palette.
  property var colors: ({
      bg: "#142620",
      dark: "#0f1e19",
      darker: "#0a1713",
      lighter: "#203b31",
      sel: "#2b5147",
      fg: "#dfede5",
      fg2: "#bed6c9",
      dim: "#91ad9f",
      zero: "#6f8f82",
      accent: "#8bcbb1",
      ink: "#0a1713",
      scrim: Qt.rgba(10 / 255, 23 / 255, 19 / 255, 0.94) // D used 0.78 over a wallpaper; live window text behind showed through free keys
    })

  signal closeRequested
  signal replaceRequested(var bind, var action)
  signal createRequested(int modmask, string keyId, var action)
  signal unbindRequested(var bind)
  // recorded: the chord came from recording, so the editor validates it first.
  signal changeKeyRequested(var bind, int modmask, string keyId, bool recorded)

  readonly property var model: Model.normalize(contract)
  readonly property bool loaded: model.families.length > 0
  property int familyIndex: 0
  property int layerIndex: 0
  readonly property var family: model.families[familyIndex] || {
    name: "",
    layers: []
  }
  readonly property int modmask: family.layers.length ? family.layers[layerIndex].modmask : 0

  // board: cursor on the board · panel: panel open on cursorKey · search: typing in the panel's
  // search · move: picking a new key for the bind that was on moveFrom · record: listening for a chord.
  property string mode: "board"
  property string cursorKey: "esc"
  property string moveFrom: ""
  property var moveBind: null       // the bind being moved, fixed when the move starts
  // An other-keys chip is addressed by index; this id finds its bind again after the list changes.
  property string otherId: ""
  property int resultIndex: 0
  property string notice: ""
  readonly property string query: keyPanel.query

  readonly property var opener: Model.openerHint(model)
  // This layer's binds with no key on the board: XF86 keys, Print, lid switches, the Caps tap, submaps.
  readonly property var otherBinds: model.others[modmask] || []
  readonly property var bind: Model.bindAt(model, modmask, mode === "move" ? moveFrom : cursorKey)
  readonly property string readOnlyReason: loaded ? Model.readOnlyReason(model, modmask, bind) : "Nothing to edit: the binds are not loaded."
  readonly property bool editable: readOnlyReason === ""
  readonly property int maxRows: 6
  readonly property var rows: mode !== "panel" && mode !== "search" || !editable ? [] : Model.search(model, keyPanel.query, modmask, cursorKey, keyPanel.query.trim() ? maxRows : 3)

  // Recording (contract `capture.conditions`): LayerWindow's inhibitor follows `recording`, which stays true
  // until every key pressed during recording is up, however recording ends, except a timeout or close.
  readonly property bool recording: mode === "record"
  property var held: ({})
  property bool commandHeld: false
  property var pending: null        // a recorded chord waiting for Enter (mode "confirm")
  property var recorded: null       // set once the chord (or Esc) is in: {modmask, keyId} or {cancel: true}
  property int liveMods: 0          // modifiers held right now, for the listening box
  property int recordLeft: 0

  // Geometry: D's 84 px unit and 64 px keys at 1440 x 810, shrinking only if the screen is narrower.
  readonly property real unit: Math.min(84, (width - 80) / Model.BOARD_UNITS)
  readonly property real keyH: 64
  readonly property real gap: 4
  readonly property real x0: (width - Model.BOARD_UNITS * unit) / 2
  readonly property real boardTop: 128

  onCursorKeyChanged: {
    var b = Model.isOther(cursorKey) ? Model.bindAt(model, modmask, cursorKey) : null;
    otherId = b ? b.id : "";
  }
  onModelChanged: {
    if (!Model.isOther(cursorKey))
      return;
    var id = otherId;
    // model.others, not otherBinds: dependent bindings have not updated yet inside this handler.
    var i = (model.others[modmask] || []).map(function (b) {
      return b.id;
    }).indexOf(id);
    if (i >= 0) {
      cursorKey = "other:" + i;
      return;
    }
    // The chip's bind is gone (unbound or moved): close its panel rather than show the next chip's.
    cursorKey = "space";
    if (mode !== "board")
      closePanel();
  }

  function keyRect(id) {
    var p = Model.locate(id), keys = Model.rowKeys(p.row), k = keys[p.col];
    return Qt.rect(x0 + k.x * unit, boardTop + p.row * (keyH + gap), k.w * unit - gap, keyH);
  }

  // A pending move or recorded chord belongs to the layer it started on: switching cancels it.
  function leaveLayer() {
    if (mode === "confirm")
      cancelConfirm();
    else if (mode === "move")
      cancelMove();
  }
  function selectFamily(i) {
    if (i < 0 || i >= model.families.length || recording)
      return;
    notice = "";
    leaveLayer();
    familyIndex = i;
    layerIndex = 0;
    if (Model.isOther(cursorKey))
      cursorKey = "space";
  }
  function selectLayer(i) {
    var n = family.layers.length;
    if (!n || recording)
      return;
    notice = "";
    leaveLayer();
    layerIndex = (i + n) % n;
    if (Model.isOther(cursorKey))
      cursorKey = "space";
  }
  function openPanel(id, withSearch) {
    var b = Model.bindAt(model, modmask, id);
    var ed = loaded && Model.readOnlyReason(model, modmask, b) === "";
    // A read-only layer has nothing to offer on a free key.
    if (!ed && !b) {
      cursorKey = id;
      closePanel();
      return;
    }
    withSearch = withSearch && ed;
    cursorKey = id;
    keyPanel.query = "";
    resultIndex = 0;
    notice = "";
    mode = withSearch ? "search" : "panel";
    if (withSearch)
      keyPanel.searchField.forceActiveFocus();
    else
      boardKeys.forceActiveFocus();
  }
  function closePanel() {
    mode = "board";
    keyPanel.query = "";
    notice = "";
    boardKeys.forceActiveFocus();
  }
  function focusSearch() {
    if (!editable)
      return;
    mode = "search";
    keyPanel.searchField.forceActiveFocus();
  }
  function moveResult(dy) {
    resultIndex = Math.max(0, Math.min(rows.length - 1, resultIndex + dy));
  }
  function applyResult(i) {
    var row = rows[i];
    if (!row || busy)
      return;
    if (!bind) {
      var why = Model.targetRefusal(model, modmask, cursorKey, null);
      if (why) {
        notice = why;
        return;
      }
    }
    mode = "panel";
    keyPanel.query = "";
    resultIndex = 0;
    boardKeys.forceActiveFocus();
    if (bind)
      replaceRequested(bind, row.action);
    else
      createRequested(modmask, cursorKey, row.action);
  }
  function unbind() {
    if (bind && editable && !busy)
      unbindRequested(bind);
  }
  function startChangeKey() {
    if (!bind || !editable || busy)
      return;
    moveFrom = cursorKey;
    moveBind = bind;
    notice = "";
    mode = "move";
    boardKeys.forceActiveFocus();
  }
  function confirmMove() {
    var b = moveBind;
    var why = Model.targetRefusal(model, modmask, cursorKey, b);
    if (why) {
      notice = why;
      return;
    }
    var target = cursorKey;
    mode = "panel";
    notice = "";
    changeKeyRequested(b, modmask, target, false);
  }
  function cancelMove() {
    cursorKey = moveFrom;
    mode = "panel";
    notice = "";
  }
  function clickKey(id) {
    if (recording)
      return;
    if (mode === "move") {
      cursorKey = id;
      confirmMove();
      return;
    }
    openPanel(id, false);
  }
  // Show a chord's key with its panel open: after a move the bind may sit on another layer or family.
  function focusChord(mask, keyId) {
    for (var f = 0; f < model.families.length; f++)
      for (var l = 0; l < model.families[f].layers.length; l++)
        if (model.families[f].layers[l].modmask === mask) {
          familyIndex = f;
          layerIndex = l;
          var keep = notice;
          openPanel(keyId, false);
          notice = keep;
          return;
        }
  }
  // Arrows walk the board; Down from its bottom row enters the other keys, Up leaves them.
  function arrow(dx, dy) {
    var n = otherBinds.length;
    if (Model.isOther(cursorKey)) {
      var i = Number(cursorKey.slice(6));
      if (dy < 0)
        cursorKey = "space";
      else if (dx)
        cursorKey = "other:" + Math.max(0, Math.min(n - 1, i + dx));
      return;
    }
    if (dy > 0 && n > 0 && Model.locate(cursorKey).row === Model.ROWS.length - 1) {
      cursorKey = "other:0";
      return;
    }
    cursorKey = Model.step(cursorKey, dx, dy);
  }
  // The panel's anchor: a board key, or an other-keys chip.
  function anchorRect(id) {
    if (Model.isOther(id)) {
      var item = otherRep.itemAt(Number(id.slice(6)));
      if (item) {
        var p = item.mapToItem(root, 0, 0);
        return Qt.rect(p.x, p.y, item.width, item.height);
      }
    }
    return keyRect(Model.isOther(id) ? "space" : id);
  }

  // ---- Recording
  function startRecord() {
    if (!editable || !bind || busy)
      return;
    if (!model.captureProven) {
      notice = "Recording unavailable: capture is not proven yet. Pick a key on the map or search for an action.";
      return;
    }
    held = {};
    commandHeld = false;
    recorded = null;
    liveMods = 0;
    notice = "";
    recordLeft = Math.ceil(recordTimeoutMs / 1000);
    mode = "record";
    boardKeys.forceActiveFocus();
  }
  // Timeout or closing the overlay: stop at once, held keys or not.
  function abortRecord(why) {
    if (!recording)
      return;
    held = {};
    mode = "panel";
    notice = why;
  }
  function recordPress(event) {
    var code = event.nativeScanCode || event.key;
    held[code] = true;
    if (!recorded && Model.isCommandKey(event.key, event.nativeScanCode))
      commandHeld = true;
    liveMods = Model.modmaskFrom(event.modifiers, commandHeld);
    if (recorded)
      return;
    if (event.key === Qt.Key_Escape && event.modifiers === Qt.NoModifier)
      recorded = {
        cancel: true
      };
    else if (!Model.isCommandKey(event.key, event.nativeScanCode) && !Model.isBareModifier(event.key))
      recorded = {
        modmask: liveMods,
        keyId: Model.keyIdFromEvent(event.key, event.nativeScanCode)
      };
  }
  function recordRelease(event) {
    if (event.isAutoRepeat)
      return;
    delete held[event.nativeScanCode || event.key];
    if (Model.isCommandKey(event.key, event.nativeScanCode))
      commandHeld = false;
    liveMods = Model.modmaskFrom(event.modifiers, commandHeld);
    if (recorded && Object.keys(held).length === 0)
      finishRecord();
  }
  function finishRecord() {
    mode = "panel";
    var r = recorded;
    if (!r || r.cancel) {
      notice = "Recording cancelled.";
      return;
    }
    var why = Model.targetRefusal(model, r.modmask, r.keyId, bind);
    if (why) {
      notice = why;
      return;
    }
    // Nothing is written until Enter: a recorded chord can still be cancelled.
    pending = {
      bind: bind,
      modmask: r.modmask,
      keyId: r.keyId
    };
    mode = "confirm";
    notice = "Move " + Model.bindName(bind) + " to " + Model.chordText(r.modmask, r.keyId) + "? Enter saves, Esc cancels.";
  }
  function confirmRecord() {
    var r = pending;
    pending = null;
    mode = "panel";
    notice = "";
    if (r && !busy)
      changeKeyRequested(r.bind, r.modmask, r.keyId, true);
  }
  function cancelConfirm() {
    pending = null;
    mode = "panel";
    notice = "Recording cancelled.";
  }

  Timer {
    interval: 1000
    repeat: true
    running: root.recording
    onTriggered: {
      root.recordLeft = Math.max(0, root.recordLeft - 1);
      if (root.recordLeft === 0)
        root.abortRecord("Recording timed out.");
    }
  }

  // Board, panel, move and record keys. A sibling of the search field, never its ancestor, so nothing
  // typed into search can reach it; the mode guard backs that up.
  Item {
    id: boardKeys
    objectName: "easybindBoardKeys"
    focus: true
    Keys.onReleased: function (event) {
      if (root.recording) {
        root.recordRelease(event);
        event.accepted = true;
      }
    }
    Keys.onPressed: function (event) {
      if (root.mode === "search")
        return;
      event.accepted = true;
      if (root.recording) {
        root.recordPress(event);
        return;
      }
      var k = event.key;
      var arrowKey = k === Qt.Key_Left || k === Qt.Key_Right || k === Qt.Key_Up || k === Qt.Key_Down;
      var dx = k === Qt.Key_Left ? -1 : (k === Qt.Key_Right ? 1 : 0);
      var dy = k === Qt.Key_Up ? -1 : (k === Qt.Key_Down ? 1 : 0);
      var enter = k === Qt.Key_Return || k === Qt.Key_Enter;
      var tab = k === Qt.Key_Tab || k === Qt.Key_Backtab;
      var back = k === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier);
      if (root.mode === "confirm") {
        if (k === Qt.Key_Escape)
          root.cancelConfirm();
        else if (enter)
          root.confirmRecord();
        return;
      }
      if (root.mode === "move") {
        if (k === Qt.Key_Escape)
          root.cancelMove();
        else if (arrowKey)
          root.arrow(dx, dy);
        else if (enter)
          root.confirmMove();
        return;
      }
      if (root.mode === "panel") {
        if (k === Qt.Key_Escape)
          root.closePanel();
        else if (arrowKey) {
          root.arrow(dx, dy);
          root.openPanel(root.cursorKey, false);
        } else if (enter || k === Qt.Key_Slash)
          root.focusSearch();
        else if (tab)
          root.selectLayer(root.layerIndex + (back ? -1 : 1));
        else if (k === Qt.Key_R)
          root.startRecord();
        else if (k === Qt.Key_Backspace || k === Qt.Key_Delete)
          root.unbind();
        else if (k === Qt.Key_C)
          root.startChangeKey();
        return;
      }
      if (k === Qt.Key_Escape)
        root.closeRequested();
      else if (arrowKey)
        root.arrow(dx, dy);
      else if (enter || k === Qt.Key_Space)
        root.openPanel(root.cursorKey, false);
      else if (tab)
        root.selectLayer(root.layerIndex + (back ? -1 : 1));
      else if (k === Qt.Key_Slash)
        root.openPanel(root.cursorKey, true);
    }
  }

  Rectangle {
    anchors.fill: parent
    visible: root.scrim
    color: root.colors.scrim
  }
  // A click outside the board and panel closes the panel, never the overlay.
  MouseArea {
    anchors.fill: parent
    onClicked: {
      if (root.recording || root.mode === "board")
        return;
      if (root.mode === "confirm") {
        root.cancelConfirm();
        return;
      }
      if (root.mode === "move")
        root.cancelMove();
      else
        root.closePanel();
    }
  }

  // ---- Header: layer name, layer tabs with counts, family switch.
  Item {
    x: root.x0
    y: 44
    width: Model.BOARD_UNITS * root.unit
    height: 30

    Row {
      anchors.verticalCenter: parent.verticalCenter
      spacing: 12
      Text {
        objectName: "easybindTitle"
        anchors.verticalCenter: parent.verticalCenter
        text: root.layerIndex === 0 ? root.family.name : Model.layerName(root.modmask)
        color: root.colors.fg
        font.family: root.fontFamily
        font.pixelSize: 17
        font.bold: true
      }
      Row {
        spacing: 2
        anchors.verticalCenter: parent.verticalCenter
        Repeater {
          model: root.family.layers
          Rectangle {
            required property var modelData
            required property int index
            readonly property bool on: index === root.layerIndex
            readonly property bool empty: modelData.count === 0
            objectName: "easybindTab" + index
            width: tabRow.implicitWidth + 18
            height: 28
            color: on ? root.colors.sel : "transparent"
            Row {
              id: tabRow
              anchors.centerIn: parent
              spacing: 5
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Model.tabLabel(modelData.modmask, root.family.name)
                color: on ? root.colors.fg : (empty ? root.colors.zero : root.colors.dim)
                font.family: root.fontFamily
                font.pixelSize: 13
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.count
                color: on ? root.colors.fg2 : (empty ? root.colors.zero : root.colors.dim)
                font.family: root.fontFamily
                font.pixelSize: 12
              }
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.selectLayer(index)
            }
          }
        }
      }
    }

    Rectangle {
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: segRow.implicitWidth + 2
      height: 30
      color: "transparent"
      border.width: 1
      border.color: root.colors.sel
      Row {
        id: segRow
        x: 1
        y: 1
        Repeater {
          model: root.model.families
          Rectangle {
            required property var modelData
            required property int index
            objectName: "easybindFamily" + index
            width: famText.implicitWidth + 22
            height: 28
            color: index === root.familyIndex ? root.colors.sel : "transparent"
            Text {
              id: famText
              anchors.centerIn: parent
              text: modelData.name
              color: index === root.familyIndex ? root.colors.fg : root.colors.dim
              font.family: root.fontFamily
              font.pixelSize: 13
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.selectFamily(index)
            }
          }
        }
      }
    }
  }

  // ---- Board
  Repeater {
    model: Model.ROWS.length
    Repeater {
      id: rowRep
      required property int index
      readonly property int row: index
      model: Model.rowKeys(row)
      KeyCap {
        required property var modelData
        readonly property var b: Model.bindAt(root.model, root.modmask, modelData.id)
        objectName: "easybindKey_" + modelData.id
        readonly property rect r: root.keyRect(modelData.id)
        x: r.x
        y: r.y
        width: r.width
        height: r.height
        keyId: modelData.id
        cap: modelData.cap
        bound: !!b
        structural: !b && (Model.isStructural(modelData.id) || modelData.id === "del")
        clickable: !Model.isStructural(modelData.id)
        lit: Model.isModKey(modelData.id) && (Model.MODKEY[modelData.id] & root.modmask) !== 0
        fill: b ? Model.groupColor(root.model, b.group, root.colors.dim) : "transparent"
        label: b ? Model.shortLabel(Model.bindName(b)) : Model.restingLabel(modelData.id)
        selected: root.cursorKey === modelData.id
        colors: root.colors
        fontFamily: root.fontFamily
        onClicked: function (id) {
          root.clickKey(id);
        }
      }
    }
  }

  Text {
    objectName: "easybindLoadState"
    visible: !root.loaded
    x: root.x0
    y: root.boardTop - 40
    text: root.model.error ? "Could not read the binds: " + root.model.error : "Reading binds…"
    color: root.model.error ? root.colors.fg : root.colors.dim
    font.family: root.fontFamily
    font.pixelSize: 14
  }

  // ---- Other keys: every bind of this layer that has no key on the board, in the legend's line and below.
  Row {
    id: otherTitle
    objectName: "easybindOtherTitle"
    visible: root.otherBinds.length > 0
    x: root.x0
    y: root.boardTop + Model.ROWS.length * (root.keyH + root.gap) + 14
    spacing: 6
    Text {
      text: "Other keys"
      color: root.colors.fg2
      font.family: root.fontFamily
      font.pixelSize: 12
    }
    Text {
      text: root.otherBinds.length
      color: root.colors.dim
      font.family: root.fontFamily
      font.pixelSize: 12
    }
  }
  Flow {
    objectName: "easybindOthers"
    x: root.x0
    y: otherTitle.y + 24
    width: Model.BOARD_UNITS * root.unit
    spacing: root.gap
    Repeater {
      id: otherRep
      model: root.otherBinds
      Rectangle {
        required property var modelData
        required property int index
        objectName: "easybindOther" + index
        width: otherRow.implicitWidth + 14
        height: 24
        radius: 4
        color: Model.groupColor(root.model, modelData.group, root.colors.dim)
        Row {
          id: otherRow
          anchors.centerIn: parent
          spacing: 6
          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Model.otherKeyName(modelData)
            color: root.colors.ink
            font.family: root.fontFamily
            font.pixelSize: 11
          }
          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Model.otherLabel(modelData)
            color: root.colors.ink
            font.family: root.fontFamily
            font.pixelSize: 12
            font.bold: true
          }
        }
        Rectangle {
          anchors.fill: parent
          anchors.margins: -3
          visible: root.cursorKey === "other:" + index
          radius: 6
          color: "transparent"
          border.width: 2
          border.color: root.colors.fg
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: root.clickKey("other:" + index)
        }
      }
    }
  }

  // ---- Legend: group counts for this layer, then free keys.
  Row {
    objectName: "easybindLegend"
    x: root.x0 + 7.4 * root.unit
    y: root.boardTop + Model.ROWS.length * (root.keyH + root.gap) + 14
    spacing: 14
    Repeater {
      model: Model.legend(root.model, root.modmask)
      Row {
        required property var modelData
        spacing: 6
        Swatch {
          anchors.verticalCenter: parent.verticalCenter
          color: modelData.color
          dashed: modelData.free
          dashColor: root.colors.dim
        }
        Text {
          text: modelData.name
          color: root.colors.fg2
          font.family: root.fontFamily
          font.pixelSize: 12
        }
        Text {
          text: modelData.count
          color: root.colors.dim
          font.family: root.fontFamily
          font.pixelSize: 12
        }
      }
    }
  }

  // ---- Hint row, or the change-key prompt while moving a bind.
  // Even gaps between the five hints, as D's space-between.
  Row {
    x: root.x0
    y: root.height - 22 - height
    visible: root.mode !== "move"
    readonly property real used: {
      var t = 0;
      for (var i = 0; i < hintRep.count; i++) {
        var it = hintRep.itemAt(i);
        if (it)
          t += it.width;
      }
      return t;
    }
    spacing: Math.max(16, (Model.BOARD_UNITS * root.unit - used) / Math.max(1, hintRep.count - 1))
    Repeater {
      id: hintRep
      model: [
        {
          pre: root.opener.text || "Opened with",
          keys: root.opener.keys,
          post: ""
        },
        {
          pre: "Click a key or move with",
          keys: ["←↑↓→"],
          post: ""
        },
        {
          pre: "",
          keys: ["/"],
          post: "search binds"
        },
        {
          pre: "",
          keys: ["Tab"],
          post: "next layer"
        },
        {
          pre: "",
          keys: ["esc"],
          post: root.mode === "board" ? "close" : (root.mode === "record" ? "cancel" : "back")
        }
      ]
      Row {
        required property var modelData
        spacing: 6
        Text {
          visible: modelData.pre !== ""
          anchors.verticalCenter: parent.verticalCenter
          text: modelData.pre
          color: root.colors.dim
          font.family: root.fontFamily
          font.pixelSize: 12
        }
        Repeater {
          model: modelData.keys
          Row {
            required property var modelData
            required property int index
            spacing: 6
            anchors.verticalCenter: parent.verticalCenter
            Text {
              visible: index > 0
              anchors.verticalCenter: parent.verticalCenter
              text: "+"
              color: root.colors.dim
              font.family: root.fontFamily
              font.pixelSize: 12
            }
            Kbd {
              text: modelData
              colors: root.colors
              fontFamily: root.fontFamily
            }
          }
        }
        Text {
          visible: modelData.post !== ""
          anchors.verticalCenter: parent.verticalCenter
          text: modelData.post
          color: root.colors.dim
          font.family: root.fontFamily
          font.pixelSize: 12
        }
      }
    }
  }

  Row {
    objectName: "easybindMovePrompt"
    visible: root.mode === "move"
    x: root.x0
    y: root.height - 22 - height
    spacing: 8
    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: root.notice || ("Move " + Model.chordText(root.modmask, root.moveFrom) + " to a dashed key:")
      color: root.notice ? root.colors.fg2 : root.colors.accent
      font.family: root.fontFamily
      font.pixelSize: 12
      font.bold: !root.notice
    }
    Kbd {
      text: "←↑↓→"
      colors: root.colors
      fontFamily: root.fontFamily
      anchors.verticalCenter: parent.verticalCenter
    }
    Kbd {
      text: "↵"
      colors: root.colors
      fontFamily: root.fontFamily
      anchors.verticalCenter: parent.verticalCenter
    }
    Text {
      text: "move here"
      color: root.colors.dim
      font.family: root.fontFamily
      font.pixelSize: 12
      anchors.verticalCenter: parent.verticalCenter
    }
    Kbd {
      text: "esc"
      colors: root.colors
      fontFamily: root.fontFamily
      anchors.verticalCenter: parent.verticalCenter
    }
    Text {
      text: "cancel"
      color: root.colors.dim
      font.family: root.fontFamily
      font.pixelSize: 12
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  // ---- Key panel, under the picked key (above it when there is no room below).
  KeyPanel {
    id: keyPanel
    objectName: "easybindPanel"
    readonly property rect anchorRect: root.anchorRect(root.cursorKey)
    visible: root.mode === "panel" || root.mode === "search" || root.mode === "record" || root.mode === "confirm"
    x: Math.max(root.x0 - 6, Math.min(anchorRect.x - 6, root.width - width - 16))
    // Pick the side against the tallest the panel gets (all result rows), so it never jumps mid-typing.
    readonly property real tallest: height + (root.editable ? (root.maxRows - root.rows.length) * rowHeight : 0)
    y: anchorRect.y + anchorRect.height + 10 + tallest <= root.height - 8 ? anchorRect.y + anchorRect.height + 10 : anchorRect.y - 10 - height
    colors: root.colors
    fontFamily: root.fontFamily
    chord: Model.chordParts(root.modmask, root.cursorKey, Model.isOther(root.cursorKey) && root.bind ? Model.otherKeyName(root.bind) : "")
    bound: !!root.bind
    actionName: root.bind ? Model.bindName(root.bind) : "Free key"
    groupName: root.bind ? Model.groupName(root.model, root.bind.group) : "Free"
    rows: root.rows
    resultIndex: root.resultIndex
    captureProven: root.model.captureProven
    editable: root.editable
    notice: root.notice || root.readOnlyReason
    recording: root.recording
    recordLeft: root.recordLeft
    heldText: root.liveMods ? Model.layerName(root.liveMods) + " + …" : ""
    busy: root.busy
    searching: root.mode === "search"
    onQueryChanged: root.resultIndex = 0
    onResultClicked: function (i) {
      root.applyResult(i);
    }
    onSearchClicked: root.focusSearch()
    onRecordClicked: root.startRecord()
    onUnbindClicked: root.unbind()
    onChangeKeyClicked: root.startChangeKey()
    confirming: root.mode === "confirm"
    onSaveClicked: root.confirmRecord()
    onBackClicked: root.recording ? root.abortRecord("Recording cancelled.") : root.mode === "confirm" ? root.cancelConfirm() : root.closePanel()
    onSearchEscape: root.closePanel()
    onSearchMove: function (dy) {
      root.moveResult(dy);
    }
    onSearchEnter: root.applyResult(root.resultIndex)
  }
}
