import QtQuick

Item {
  id: root

  required property string source
  signal failed()

  Image {
    anchors.centerIn: parent
    // About half the tile, with an equal whole number of pixels on both sides.
    width: parent.width - 2 * Math.floor(parent.width / 4)
    height: parent.height - 2 * Math.floor(parent.height / 4)
    source: root.source
    // Scaling down by more than two skips pixels and makes the edges jagged.
    sourceSize.width: width * 2
    sourceSize.height: height * 2
    fillMode: Image.PreserveAspectFit
    // Cached icons are small local files; loading them at once avoids an empty frame.
    asynchronous: false
    onStatusChanged: if (status === Image.Error) root.failed()
  }
}
