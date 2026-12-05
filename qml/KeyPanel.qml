import QtQuick

// The panel under a picked key: shortcut, action, group, search to replace, footer actions.
// It owns no state: EasybindView drives it and decides what every key press means.
Rectangle {
  id: panel

  property var colors
  property string fontFamily
  property var chord: []          // [{text, accent}]
  property string actionName: ""
  property string groupName: ""
  property bool bound: false
  property var rows: []           // Model.search rows
  property int resultIndex: 0
  property bool captureProven: false
  property string notice: ""
  property bool searching: false
  // False on read-only binds and layers: no search, results, record, unbind or change key.
  property bool editable: true
  readonly property real rowHeight: 31
  // Listening for a chord: the search box becomes the listening box and only esc stays in the footer.
  property bool recording: false
  // A recorded chord waits for Enter: the footer offers save and cancel only.
  property bool confirming: false
  property int recordLeft: 0
  property string heldText: ""
  // A easybind call is running: edits wait.
  property bool busy: false
  property alias query: field.text
  readonly property alias searchField: field

  signal resultClicked(int index)
  signal searchClicked
  signal recordClicked
  signal saveClicked
  signal unbindClicked
  signal changeKeyClicked
  signal backClicked
  // Keys the search field hands back; every other key stays inside the field.
  signal searchEscape
  signal searchMove(int dy)
  signal searchEnter

  width: 360
  height: column.implicitHeight + 4
  color: colors.bg
  border.width: 2
  border.color: colors.accent

  // Swallow clicks so they never reach the board or the scrim behind.
  MouseArea {
    anchors.fill: parent
  }

  Column {
    id: column
    x: 2
    y: 2
    width: parent.width - 4

    Item {
      width: parent.width
      height: head.implicitHeight + 20
      Column {
        id: head
        x: 10
        y: 10
        width: parent.width - 20
        spacing: 8
        Item {
          width: parent.width
          height: chordRow.implicitHeight
          Row {
            id: chordRow
            spacing: 4
            Repeater {
              model: panel.chord
              Row {
                required property var modelData
                required property int index
                spacing: 4
                Text {
                  visible: index > 0
                  anchors.verticalCenter: parent.verticalCenter
                  text: "+"
                  color: panel.colors.dim
                  font.family: panel.fontFamily
                  font.pixelSize: 12
                }
                Rectangle {
                  width: chipText.implicitWidth + 14
                  height: chipText.implicitHeight + 4
                  radius: 3
                  color: modelData.accent ? panel.colors.accent : panel.colors.fg
                  Text {
                    id: chipText
                    anchors.centerIn: parent
                    text: modelData.text
                    color: panel.colors.ink
                    font.family: panel.fontFamily
                    font.pixelSize: 12
                    font.bold: true
                  }
                }
              }
            }
          }
          Text {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: panel.groupName
            color: panel.colors.dim
            font.family: panel.fontFamily
            font.pixelSize: 13
          }
        }
        Text {
          objectName: "panelActionName"
          width: parent.width
          text: panel.actionName
          elide: Text.ElideRight
          color: panel.bound ? panel.colors.fg : panel.colors.dim
          font.family: panel.fontFamily
          font.pixelSize: 16
          font.bold: true
        }
      }
    }

    Rectangle {
      objectName: "easybindListening"
      visible: panel.recording
      x: 10
      width: parent.width - 20
      height: 32
      color: panel.colors.dark
      border.width: 1
      border.color: panel.colors.accent
      Rectangle {
        id: recDot
        x: 11
        anchors.verticalCenter: parent.verticalCenter
        width: 8
        height: 8
        radius: 4
        color: panel.colors.accent
      }
      Text {
        anchors.left: recDot.right
        anchors.leftMargin: 9
        anchors.verticalCenter: parent.verticalCenter
        text: panel.heldText || "Press the new shortcut…"
        color: panel.colors.fg
        font.family: panel.fontFamily
        font.pixelSize: 13
      }
      Text {
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: panel.recordLeft + "s"
        color: panel.colors.dim
        font.family: panel.fontFamily
        font.pixelSize: 12
      }
    }

    // Search: "/" focuses it. Typing here never reaches the board.
    Rectangle {
      objectName: "easybindSearchBox"
      visible: panel.editable && !panel.recording && !panel.confirming
      x: 10
      width: parent.width - 20
      height: 32
      color: panel.colors.dark
      border.width: 1
      border.color: panel.searching ? panel.colors.accent : panel.colors.sel

      Text {
        id: glass
        x: 10
        anchors.verticalCenter: parent.verticalCenter
        text: "󰍉"
        color: panel.searching ? panel.colors.fg : panel.colors.dim
        font.family: panel.fontFamily
        font.pixelSize: 13
      }
      Text {
        id: placeholder
        anchors.left: glass.right
        anchors.leftMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        visible: field.text === ""
        text: panel.bound ? "Replace with…" : "Bind to…"
        color: panel.searching ? panel.colors.fg : panel.colors.dim
        font.family: panel.fontFamily
        font.pixelSize: 13
      }
      TextInput {
        id: field
        objectName: "easybindSearch"
        anchors.left: glass.right
        anchors.leftMargin: 8
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        clip: true
        color: panel.colors.fg
        selectionColor: panel.colors.sel
        font.family: panel.fontFamily
        font.pixelSize: 13
        // The caret sits after the placeholder while empty, as in D.
        leftPadding: text === "" && activeFocus ? placeholder.implicitWidth + 2 : 0
        cursorDelegate: Rectangle {
          width: 1
          color: panel.colors.fg
          visible: field.activeFocus
        }

        Keys.onPressed: function (event) {
          if (event.key === Qt.Key_Escape) {
            panel.searchEscape();
            event.accepted = true;
          } else if (event.key === Qt.Key_Up) {
            panel.searchMove(-1);
            event.accepted = true;
          } else if (event.key === Qt.Key_Down) {
            panel.searchMove(1);
            event.accepted = true;
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            panel.searchEnter();
            event.accepted = true;
          } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
            // Never let these escape the field: Tab would switch layers, an empty-field
            // Backspace would bubble towards unbind.
            event.accepted = true;
          } else if ((event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete) && field.text === "") {
            event.accepted = true;
          }
        }
      }
      MouseArea {
        anchors.fill: parent
        visible: !panel.searching
        onClicked: panel.searchClicked()
      }
    }

    Item {
      width: 1
      height: 6
    }

    Repeater {
      model: panel.rows
      Rectangle {
        required property var modelData
        required property int index
        objectName: "easybindResult" + index
        x: 2
        width: column.width - 4
        height: panel.rowHeight
        color: index === panel.resultIndex && panel.searching ? panel.colors.sel : "transparent"

        Swatch {
          x: 10
          anchors.verticalCenter: parent.verticalCenter
          color: modelData.color || panel.colors.dim
          dashed: modelData.kind !== "action"
          dashColor: panel.colors.dim
        }
        Text {
          x: 30
          width: parent.width - x - detail.width - enter.width - 26
          anchors.verticalCenter: parent.verticalCenter
          text: modelData.name
          elide: Text.ElideRight
          color: panel.colors.fg
          font.family: panel.fontFamily
          font.pixelSize: 13
        }
        Text {
          id: detail
          anchors.right: enter.left
          anchors.rightMargin: enter.visible ? 10 : 0
          anchors.verticalCenter: parent.verticalCenter
          text: modelData.detail
          color: index === panel.resultIndex && panel.searching ? panel.colors.fg2 : panel.colors.dim
          font.family: panel.fontFamily
          font.pixelSize: 12
        }
        Kbd {
          id: enter
          anchors.right: parent.right
          anchors.rightMargin: 10
          anchors.verticalCenter: parent.verticalCenter
          visible: index === panel.resultIndex && panel.searching
          width: visible ? implicitWidth : 0
          text: "↵"
          colors: panel.colors
          fontFamily: panel.fontFamily
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: panel.resultClicked(index)
        }
      }
    }

    Item {
      width: 1
      height: 6
    }

    Text {
      objectName: "easybindNotice"
      x: 12
      width: parent.width - 24
      visible: panel.notice !== ""
      text: panel.notice
      wrapMode: Text.Wrap
      color: panel.colors.fg2
      font.family: panel.fontFamily
      font.pixelSize: 12
      bottomPadding: 8
    }

    Rectangle {
      width: parent.width
      height: 1
      color: panel.colors.lighter
    }

    Flow {
      x: 12
      width: parent.width - 24
      topPadding: 9
      bottomPadding: 9
      spacing: 16
      Repeater {
        model: [
          {
            key: "R",
            text: panel.captureProven ? "record chord" : "recording unavailable",
            on: panel.captureProven && panel.bound && !panel.busy,
            act: "record"
          },
          {
            key: "⌫",
            text: "unbind",
            on: panel.bound && !panel.busy,
            act: "unbind"
          },
          {
            key: "C",
            text: "change key",
            on: panel.bound && !panel.busy,
            act: "change"
          },
          {
            key: "esc",
            text: panel.recording || panel.confirming ? "cancel" : "back",
            on: true,
            act: "back"
          },
          {
            key: "↵",
            text: "save",
            on: !panel.busy,
            act: "save"
          }
        ].filter(function (f) {
          if (panel.confirming)
            return f.act === "save" || f.act === "back";
          return f.act === "back" || (panel.editable && !panel.recording && f.act !== "save");
        })
        Item {
          required property var modelData
          objectName: "easybindFoot_" + modelData.act
          width: footRow.implicitWidth
          height: footRow.implicitHeight
          opacity: modelData.on ? 1 : 0.55
          Row {
            id: footRow
            spacing: 6
            Kbd {
              text: modelData.key
              colors: panel.colors
              fontFamily: panel.fontFamily
              anchors.verticalCenter: parent.verticalCenter
            }
            Text {
              text: modelData.text
              color: panel.colors.dim
              font.family: panel.fontFamily
              font.pixelSize: 12
              anchors.verticalCenter: parent.verticalCenter
            }
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (modelData.act === "record")
                panel.recordClicked();
              else if (modelData.act === "unbind")
                panel.unbindClicked();
              else if (modelData.act === "change")
                panel.changeKeyClicked();
              else if (modelData.act === "save")
                panel.saveClicked();
              else
                panel.backClicked();
            }
          }
        }
      }
    }
  }
}
