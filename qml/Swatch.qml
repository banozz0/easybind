import QtQuick
import QtQuick.Shapes

// A 10 px group swatch: filled for a group, a dashed outline for free keys or your own command.
Item {
  id: swatch
  property color color: "transparent"
  property bool dashed: false
  property color dashColor: "transparent"
  width: 10
  height: 10

  Rectangle {
    anchors.fill: parent
    visible: !swatch.dashed
    radius: 2
    color: swatch.color
  }
  Shape {
    anchors.fill: parent
    visible: swatch.dashed
    ShapePath {
      strokeColor: swatch.dashColor
      strokeWidth: 1
      strokeStyle: ShapePath.DashLine
      dashPattern: [2, 2]
      fillColor: "transparent"
      PathRectangle {
        x: 0.5
        y: 0.5
        width: 9
        height: 9
        radius: 2
      }
    }
  }
}
