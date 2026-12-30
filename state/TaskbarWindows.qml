pragma Singleton
import QtQuick

// Every window of the taskbar, on all screens. A press on any of them is a
// press inside the taskbar; OpenClients.qml has the one focus grab that turns
// a press elsewhere into dismiss(). Windows join through TaskbarMember.
QtObject {
  id: root

  property var members: []
  readonly property var windows: members.map(function(member) { return member.window }).filter(Boolean)
  readonly property bool anyOpen: members.some(function(member) { return member.open })

  // Whether the focus grab is held, and the members that may have their popup
  // on screen. The order matters to Hyprland:
  // - A popup gets the keyboard when it maps under a held grab. Taking the grab
  //   afterwards gives the keyboard to the window under the pointer instead.
  // - Unmapping a popup can clear a held grab, which would close the popup that
  //   replaces it. So the grab is released first and taken again a bit later.
  property bool grabbing: false
  property var shown: []
  readonly property Timer regrabTimer: Timer {
    interval: 50
    onTriggered: root.show()
  }

  // Runs one turn after a change, so that a popup closed and reopened by the
  // same press stays as it is.
  function changed() { Qt.callLater(sync) }
  function sync() {
    var remaining = shown.filter(function(member) { return members.indexOf(member) >= 0 && member.open })
    if (remaining.length < shown.length) {
      grabbing = false
      shown = remaining
      regrabTimer.restart()
    } else if (!regrabTimer.running) {
      show()
    }
  }
  function show() {
    grabbing = anyOpen
    shown = members.filter(function(member) { return member.open })
  }

  function join(member) {
    members = members.concat([member])
    changed()
  }
  function leave(member) {
    members = members.filter(function(other) { return other !== member })
    changed()
  }

  // Closes whatever is open, on every screen or only on the given one.
  function dismiss(screen) {
    members.filter(function(member) {
      return member.open && (!screen || member.window.screen === screen)
    }).forEach(function(member) { member.dismissed() })
  }
}
