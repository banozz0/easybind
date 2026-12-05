import QtQuick
import QtQuick.Shapes

// One key of the board: group-coloured when bound, dashed when free, dark when structural.
Item {
  id: key

  property string keyId: ""
  property string cap: ""
  property string label: ""
  property color fill: "transparent"
  property bool bound: false
  property bool structural: false
  property bool lit: false
  property bool selected: false
  property bool clickable: true
  property var colors
  property string fontFamily

  signal clicked(string keyId)

  readonly property bool free: !bound && !structural
  readonly property color ink: bound || lit ? colors.ink : (structural ? colors.fg2 : colors.dim)

  Rectangle {
    anchors.fill: parent
    visible: !key.free
    radius: 4
    color: key.bound ? key.fill : (key.lit ? key.colors.accent : key.colors.dark)
  }

  // Free keys read as dashed outlines, as in D; the dark fill keeps live window text behind the
  // overlay from showing through them.
  Rectangle {
    anchors.fill: parent
    visible: key.free
    radius: 4
    color: key.colors.darker
    opacity: 0.85
  }

  Shape {
    anchors.fill: parent
    visible: key.free
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
      strokeColor: key.colors.sel
      strokeWidth: 1
      strokeStyle: ShapePath.DashLine
      dashPattern: [3, 3]
      fillColor: "transparent"
      PathRectangle {
        x: 0.5
        y: 0.5
        width: key.width - 1
        height: key.height - 1
        radius: 4
      }
    }
  }

  Text {
    x: 5
    y: 4
    text: key.cap
    color: key.structural && !key.lit ? key.colors.dim : key.ink
    font.family: key.fontFamily
    font.pixelSize: 11
  }

  Text {
    x: 5
    width: key.width - 10
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 4
    text: key.label
    visible: text !== ""
    elide: Text.ElideRight
    color: key.ink
    font.family: key.fontFamily
    font.pixelSize: 12
    font.bold: true
  }

  // Selection: a 2 px ring outside the key, as D's outline-offset.
  Rectangle {
    anchors.fill: parent
    anchors.margins: -4
    visible: key.selected
    radius: 6
    color: "transparent"
    border.width: 2
    border.color: key.colors.fg
  }

  MouseArea {
    anchors.fill: parent
    enabled: key.clickable
    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
    onClicked: key.clicked(key.keyId)
  }
}
