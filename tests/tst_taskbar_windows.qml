import QtQuick
import QtTest
import "../components"
import "../state"

TestCase {
  id: test
  name: "TaskbarWindows"

  Component {
    id: windowComponent
    QtObject {
      id: window
      property string screen: "one"
      property bool open: false
      readonly property TaskbarMember member: TaskbarMember {
        window: window
        open: window.open
        onDismissed: window.open = false
      }
    }
  }

  function test_new_window_is_included_until_destroyed() {
    var window = windowComponent.createObject(test)
    compare(TaskbarWindows.windows.length, 1)
    compare(TaskbarWindows.windows[0], window)
    window.open = true
    verify(TaskbarWindows.anyOpen)

    window.destroy()
    tryCompare(TaskbarWindows, "anyOpen", false)
    compare(TaskbarWindows.windows.length, 0)
  }

  function test_dismiss_closes_everything_or_one_screen() {
    var first = createTemporaryObject(windowComponent, test, { open: true })
    var second = createTemporaryObject(windowComponent, test, { open: true, screen: "two" })

    TaskbarWindows.dismiss("two")
    verify(first.open)
    verify(!second.open)
    second.open = true
    TaskbarWindows.dismiss()
    verify(!TaskbarWindows.anyOpen)
  }

  function test_popup_is_shown_only_under_a_held_grab() {
    var menu = createTemporaryObject(windowComponent, test, { open: true })
    var chooser = createTemporaryObject(windowComponent, test)
    tryCompare(menu.member, "shown", true)
    verify(TaskbarWindows.grabbing)

    menu.open = false
    chooser.open = true
    tryCompare(menu.member, "shown", false)
    verify(!TaskbarWindows.grabbing, "released before the menu unmaps")
    verify(!chooser.member.shown, "waits for the next grab")
    tryCompare(chooser.member, "shown", true)
    verify(TaskbarWindows.grabbing)

    chooser.open = false
    wait(100)
    verify(!TaskbarWindows.grabbing)
  }

  function test_reopening_at_once_keeps_the_popup_and_the_grab() {
    var menu = createTemporaryObject(windowComponent, test, { open: true })
    tryCompare(menu.member, "shown", true)
    menu.open = false
    menu.open = true
    wait(1)
    verify(menu.member.shown)
    verify(TaskbarWindows.grabbing)
  }

  function test_popup_destroyed_while_open_releases_the_grab() {
    var menu = windowComponent.createObject(test, { open: true })
    tryCompare(TaskbarWindows, "grabbing", true)
    menu.destroy()
    tryCompare(TaskbarWindows, "grabbing", false)
    compare(TaskbarWindows.shown.length, 0)
  }
}
