import QtQuick
import qs.Commons
import qs.Ui
import "../lib/Popup.js" as Popup

// A menu of options for whatever was clicked (`subject`). Each option is
//   { label: "Text", visible: function(subject) -> bool, run: function(subject) }
// `visible` may be left out. It is asked once, when the menu opens.
TaskbarPopup {
  id: root

  property string title: ""
  property var options: []
  property var subject: null
  property var rows: []
  // The one lit row, for mouse and keyboard alike. It must not depend on
  // hover or focus state, which can change while the pointer rests on a row.
  property int highlight: 0

  function openFor(nextSubject, top) {
    subject = nextSubject
    rows = Popup.visibleOptions(options, subject)
    highlight = 0
    rowTop = top
    open = rows.length > 0
  }

  function run(index) {
    var option = rows[index]
    if (!open || !option) return
    close()
    option.run(subject)
  }

  initialFocus: list

  PopupLabel {
    visible: text !== ""
    width: parent.width
    text: root.title
    font.weight: Font.DemiBold
  }

  Column {
    id: list
    width: parent.width
    Keys.onUpPressed: root.highlight = Popup.movedIndex(root.highlight, -1, root.rows.length)
    Keys.onDownPressed: root.highlight = Popup.movedIndex(root.highlight, 1, root.rows.length)
    Keys.onReturnPressed: root.run(root.highlight)
    Keys.onEnterPressed: root.run(root.highlight)
    Keys.onSpacePressed: root.run(root.highlight)

    Repeater {
      model: root.rows
      Rectangle {
        id: row
        required property var modelData
        required property int index
        width: list.width
        height: Style.space(32)
        radius: Style.cornerRadius
        color: root.highlight === index ? Style.hoverFillFor(Color.bar.text, Color.accent, Color.urgent) : "transparent"

        PopupLabel {
          anchors { fill: parent; leftMargin: Style.space(8); rightMargin: Style.space(8) }
          verticalAlignment: Text.AlignVCenter
          text: row.modelData.label
        }
        MouseArea {
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onContainsMouseChanged: if (containsMouse) root.highlight = row.index
          onClicked: root.run(row.index)
        }
      }
    }
  }
}
