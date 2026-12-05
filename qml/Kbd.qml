import QtQuick

// A key hint chip, as D's <kbd>.
Rectangle {
  id: chip
  property string text: ""
  property var colors
  property string fontFamily
  implicitWidth: label.implicitWidth + 10
  implicitHeight: label.implicitHeight + 2
  radius: 3
  color: "transparent"
  border.width: 1
  border.color: colors.sel

  Text {
    id: label
    anchors.centerIn: parent
    text: chip.text
    color: chip.colors.dim
    font.family: chip.fontFamily
    font.pixelSize: 11
  }
}
