import QtQuick

Item {
  id: root

  required property string source
  signal failed()

  Image {
    anchors.centerIn: parent
    width: parent.width * 0.5
    height: parent.height * 0.5
    source: root.source
    sourceSize.width: width * 3
    sourceSize.height: height * 3
    fillMode: Image.PreserveAspectFit
    // Cached icons are small local files; loading them at once avoids an empty frame.
    asynchronous: false
    onStatusChanged: if (status === Image.Error) root.failed()
  }
}
