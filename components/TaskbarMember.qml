import QtQuick
import "../state"

// Makes `window` part of the taskbar for as long as this object exists.
// TaskbarPopup has one built in; other window types declare their own.
QtObject {
  id: root

  required property var window
  // Whether there is something here for an outside click to close.
  property bool open: false
  // Follows `open` once the focus grab is ready for it. A popup that needs the
  // keyboard must be visible only while this is true.
  readonly property bool shown: TaskbarWindows.shown.indexOf(root) >= 0
  signal dismissed()
  onOpenChanged: TaskbarWindows.changed()

  Component.onCompleted: TaskbarWindows.join(root)
  Component.onDestruction: TaskbarWindows.leave(root)
}
