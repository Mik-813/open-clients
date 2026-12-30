import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "../lib/ClientIcons.js" as ClientIcons
import "../lib/IconMenu.js" as MenuLogic

// Right-click menu of a window: "Choose icon" lists the icons on this system
// that suit it, best first, with a search field for all the others.
// Its own layer surface, so the search field can take keyboard focus.
PanelWindow {
  id: root

  required property var dockWindow
  // Space the dock covers without reserving it (overlay mode).
  property real dockInset: 0
  required property string script
  property color background: Color.bar.background
  // The icon the client shows now, as printed by client-icons.py, or null.
  property var currentIcon: null

  property var client: null
  property var launcher: null
  property bool choosing: false
  property real rowTop: 0
  readonly property bool menuOpen: client !== null

  property var search: MenuLogic.newSearch()
  property var candidates: []
  property bool loading: false
  property bool failed: false
  readonly property int limit: 60

  signal iconPicked(var client, string source)
  signal automaticRequested(var client)

  readonly property color accent: Color.accent
  readonly property color text: Color.bar.text
  readonly property color hoverFill: Style.hoverFillFor(text, accent, Color.urgent)

  function openFor(nextClient, nextLauncher, item) {
    rowTop = item.mapToItem(dockWindow.contentItem, 0, 0).y
    client = nextClient
    launcher = nextLauncher || null
    choosing = false
    candidates = []
    searchInput.text = ""
    fetch()
  }

  function close() {
    client = null
    candidates = []
    searchDelay.stop()
    MenuLogic.want(search, null)
  }

  function choose() {
    choosing = true
    takeFocus()
  }

  function pick(candidate) {
    if (!candidate || !client) return
    iconPicked(client, candidate.source)
    close()
  }

  function fetch() {
    searchDelay.stop()
    loading = true
    failed = false
    var request = ClientIcons.searchRequest(client, launcher)
    request.limit = limit
    var query = searchInput.text.trim()
    if (query) request.query = query
    start(MenuLogic.want(search, request))
  }

  function start(request) {
    if (!request) return
    candidatesProcess.command = ["python3", script, "candidates", JSON.stringify(request)]
    candidatesProcess.running = true
  }

  function finish(raw) {
    var result = MenuLogic.finish(search, raw)
    start(result.next)
    if (!result.current) return
    loading = false
    failed = result.candidates === null
    candidates = result.candidates || []
    grid.currentIndex = candidates.length ? 0 : -1
    grid.positionViewAtBeginning()
  }

  Process {
    id: candidatesProcess
    command: []
    stdout: StdioCollector { id: candidatesOut; waitForEnd: true }
    onExited: root.finish(candidatesOut.text)
  }

  Timer { id: searchDelay; interval: 150; onTriggered: root.fetch() }

  // Follows menuOpen one turn later: a right-click on another client closes and
  // reopens the menu at once, and the surface should stay mapped through that.
  property bool shown: false
  onMenuOpenChanged: Qt.callLater(syncShown)
  function syncShown() {
    shown = menuOpen
    if (shown) takeFocus()
  }

  // Exclusive for a moment, then OnDemand, as in Omarchy's KeyboardPanel.
  // OnDemand alone doesn't always bring the keyboard here, and staying
  // Exclusive would swallow every click outside the menu.
  property bool focusPrimed: false
  function takeFocus() {
    focusPrimed = false
    focusTimer.restart()
  }
  Timer {
    id: focusTimer
    interval: 75
    onTriggered: {
      root.focusPrimed = true
      if (root.choosing) searchInput.forceActiveFocus()
      else chooseRow.forceActiveFocus()
    }
  }

  visible: shown
  screen: dockWindow.screen
  anchors { right: true; top: true }
  margins.right: dockInset + Style.space(8)
  margins.top: MenuLogic.menuTop(rowTop, implicitHeight, dockWindow.height, Style.space(8))
  implicitWidth: Style.space(choosing ? 340 : 220)
  implicitHeight: content.implicitHeight + Style.space(24)
  color: "transparent"
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: 0
  WlrLayershell.namespace: "mik-open-clients-icon-menu"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: !shown ? WlrKeyboardFocus.None
    : focusPrimed ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive

  // Presses on the sidebar are handled there; any other outside click closes.
  HyprlandFocusGrab {
    active: root.shown
    windows: [root, root.dockWindow]
    onCleared: root.close()
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: Color.bar.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component ActionRow: Rectangle {
    id: action
    property string label: ""
    signal triggered()
    width: parent ? parent.width : 0
    height: Style.space(32)
    radius: Style.cornerRadius
    color: actionHover.hovered || activeFocus ? Style.hoverFillFor(Color.bar.text, Color.accent, Color.urgent) : "transparent"
    Keys.onReturnPressed: triggered()
    Keys.onEnterPressed: triggered()
    Keys.onSpacePressed: triggered()
    HoverHandler { id: actionHover }
    Label {
      anchors { fill: parent; leftMargin: Style.space(8); rightMargin: Style.space(8) }
      verticalAlignment: Text.AlignVCenter
      text: action.label
    }
    MouseArea {
      id: actionMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: action.triggered()
    }
  }

  Rectangle {
    anchors.fill: parent
    radius: Style.cornerRadius
    color: root.background
    border.width: 1
    border.color: Util.alpha(root.accent, Style.normalBorderAlpha)

    FocusScope {
      anchors.fill: parent
      focus: true
      Keys.onEscapePressed: root.close()

      Column {
        id: content
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Style.space(12) }
        spacing: Style.space(8)

        Label {
          width: parent.width
          text: {
            if (!root.client) return ""
            var name = String(root.client.class || root.client.initialClass || root.client.title || "")
            return root.choosing ? "Icon for every " + name + " window" : name
          }
          font.weight: Font.DemiBold
        }

        Column {
          visible: !root.choosing
          width: parent.width
          ActionRow {
            id: chooseRow
            focus: true
            label: "Choose icon"
            KeyNavigation.down: automaticRow.visible ? automaticRow : null
            onTriggered: root.choose()
          }
          ActionRow {
            id: automaticRow
            visible: Boolean(root.currentIcon && root.currentIcon.kind === "picked")
            label: "Use automatic icon"
            KeyNavigation.up: chooseRow
            onTriggered: {
              root.automaticRequested(root.client)
              root.close()
            }
          }
        }

        Rectangle {
          visible: root.choosing
          width: parent.width
          height: Style.space(32)
          radius: Style.cornerRadius
          color: Util.alpha(root.text, Style.normalFillAlpha)
          border.width: 1
          border.color: Util.alpha(searchInput.activeFocus ? root.accent : root.text, searchInput.activeFocus ? Style.selectedBorderAlpha : Style.hoverBorderAlpha)
          TextInput {
            id: searchInput
            anchors { fill: parent; leftMargin: Style.space(8); rightMargin: Style.space(8) }
            verticalAlignment: TextInput.AlignVCenter
            clip: true
            color: root.text
            selectionColor: Util.alpha(root.accent, Style.selectionFillAlpha)
            selectedTextColor: root.text
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            maximumLength: 80
            onTextEdited: {
              // Whatever is still being fetched is for the old text.
              MenuLogic.want(root.search, null)
              root.loading = true
              searchDelay.restart()
            }
            function move(step) { grid.currentIndex = MenuLogic.movedIndex(grid.currentIndex, step, grid.count) }
            // Not while loading: the highlighted icon is about to be replaced.
            function pickCurrent() { if (!root.loading) root.pick(root.candidates[grid.currentIndex]) }
            Keys.onDownPressed: move(grid.columns)
            Keys.onUpPressed: move(-grid.columns)
            Keys.onTabPressed: move(1)
            Keys.onBacktabPressed: move(-1)
            Keys.onReturnPressed: pickCurrent()
            Keys.onEnterPressed: pickCurrent()
            Label {
              anchors.verticalCenter: parent.verticalCenter
              visible: !searchInput.text
              text: "Search all icons"
              opacity: 0.45
            }
          }
        }

        Item {
          visible: root.choosing
          width: parent.width
          height: Math.min(Style.space(312), Math.max(Style.space(104), root.dockWindow.height - Style.space(140)))

          GridView {
            id: grid
            readonly property int columns: 4
            anchors.fill: parent
            clip: true
            interactive: false
            boundsBehavior: Flickable.StopAtBounds
            cellWidth: Math.floor(width / columns)
            cellHeight: Style.space(78)
            opacity: root.loading ? 0.5 : 1
            model: root.candidates
            WheelScroll { flickable: grid }

            delegate: Item {
              id: cell
              required property var modelData
              required property int index
              readonly property bool current: Boolean(root.currentIcon && root.currentIcon.source === modelData.source)
              width: grid.cellWidth
              height: grid.cellHeight

              Rectangle {
                anchors { fill: parent; margins: Style.space(2) }
                radius: Style.cornerRadius
                color: cellMouse.containsMouse || grid.currentIndex === cell.index ? root.hoverFill : "transparent"
                border.width: cell.current ? 1 : 0
                border.color: root.accent

                Image {
                  id: preview
                  anchors { top: parent.top; topMargin: Style.space(8); horizontalCenter: parent.horizontalCenter }
                  width: Style.space(36)
                  height: width
                  source: ClientIcons.imageUrl({ image: cell.modelData.source })
                  sourceSize.width: width * 2
                  sourceSize.height: height * 2
                  fillMode: Image.PreserveAspectFit
                  asynchronous: true
                }
                Label {
                  anchors { left: parent.left; right: parent.right; top: preview.bottom; margins: Style.space(4) }
                  horizontalAlignment: Text.AlignHCenter
                  text: cell.modelData.name
                  elide: Text.ElideMiddle
                  font.pixelSize: Style.font.bodySmall
                  opacity: 0.8
                }
                MouseArea {
                  id: cellMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.pick(cell.modelData)
                }
              }
            }
          }

          Label {
            anchors.centerIn: parent
            width: parent.width
            visible: !root.candidates.length
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            opacity: 0.6
            text: root.loading ? "Looking for icons..."
              : root.failed ? "Could not read the icons on this system."
              : searchInput.text.trim() ? "No icon has a name like that."
              : "No icon matches this app. Search for one above."
          }
        }

        Label {
          visible: root.choosing && root.candidates.length >= root.limit
          width: parent.width
          text: "Showing the best " + root.limit + ". Search to find others."
          font.pixelSize: Style.font.bodySmall
          opacity: 0.6
        }
      }
    }
  }
}
