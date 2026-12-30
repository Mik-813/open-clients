import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Ui
import "../lib/ClientIcons.js" as ClientIcons
import "../lib/IconChooser.js" as Search
import "../lib/Popup.js" as Popup

// Lists the icons on this system that suit a window, best first, with a search
// field for all the others.
TaskbarPopup {
  id: root

  required property string script
  // The icon the client shows now, as printed by client-icons.py, or null.
  property var currentIcon: null

  property var client: null
  property var launcher: null

  property var search: Search.newSearch()
  property var candidates: []
  property bool loading: false
  property bool failed: false
  readonly property int limit: 60

  signal iconPicked(var client, string source)

  readonly property color accent: Color.accent
  readonly property color text: Color.bar.text
  readonly property color hoverFill: Style.hoverFillFor(text, accent, Color.urgent)

  cardWidth: Style.space(340)
  initialFocus: searchInput

  function openFor(nextClient, nextLauncher, top) {
    client = nextClient
    launcher = nextLauncher || null
    candidates = []
    searchInput.text = ""
    rowTop = top
    open = true
    fetch()
  }

  onOpenChanged: {
    if (open) return
    candidates = []
    searchDelay.stop()
    Search.want(search, null)
  }

  function pick(candidate) {
    if (!candidate || !open) return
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
    start(Search.want(search, request))
  }

  function start(request) {
    if (!request) return
    candidatesProcess.command = ["python3", script, "candidates", JSON.stringify(request)]
    candidatesProcess.running = true
  }

  function finish(raw) {
    var result = Search.finish(search, raw)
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

  PopupLabel {
    width: parent.width
    text: root.client ? "Icon for every " + ClientIcons.clientName(root.client) + " window" : ""
    font.weight: Font.DemiBold
  }

  Rectangle {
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
        Search.want(root.search, null)
        root.loading = true
        searchDelay.restart()
      }
      function move(step) { grid.currentIndex = Popup.movedIndex(grid.currentIndex, step, grid.count) }
      // Not while loading: the highlighted icon is about to be replaced.
      function pickCurrent() { if (!root.loading) root.pick(root.candidates[grid.currentIndex]) }
      Keys.onDownPressed: move(grid.columns)
      Keys.onUpPressed: move(-grid.columns)
      Keys.onTabPressed: move(1)
      Keys.onBacktabPressed: move(-1)
      Keys.onReturnPressed: pickCurrent()
      Keys.onEnterPressed: pickCurrent()
      PopupLabel {
        anchors.verticalCenter: parent.verticalCenter
        visible: !searchInput.text
        text: "Search all icons"
        opacity: 0.45
      }
    }
  }

  Item {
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
          PopupLabel {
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

    PopupLabel {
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

  PopupLabel {
    visible: root.candidates.length >= root.limit
    width: parent.width
    text: "Showing the best " + root.limit + ". Search to find others."
    font.pixelSize: Style.font.bodySmall
    opacity: 0.6
  }
}
