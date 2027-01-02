const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const test = require("node:test")
const vm = require("node:vm")

const root = path.join(__dirname, "..")
const read = (file) => fs.readFileSync(path.join(root, file), "utf8")
const popup = {}
vm.runInNewContext(read("lib/Popup.js").replace(/^\.pragma library\s*/, ""), popup)

test("keeps a popup on the screen", () => {
  assert.equal(popup.top(200, 100, 800, 8, 0), 200)
  assert.equal(popup.top(780, 400, 800, 8, 0), 392)
  assert.equal(popup.top(780, 900, 800, 8, 0), 8)
})

test("keeps a popup level with its row when the dock has a gap", () => {
  // An 800 high screen: the dock is 784 high and starts at 8.
  assert.equal(popup.top(200, 100, 784, 8, 8), 208)
  assert.equal(popup.top(0, 100, 784, 8, 8), 8)
  assert.equal(popup.top(780, 400, 784, 8, 8), 392)
})

test("the keyboard selection stays inside the list", () => {
  assert.equal(popup.movedIndex(0, 4, 10), 4)
  assert.equal(popup.movedIndex(8, 4, 10), 9)
  assert.equal(popup.movedIndex(1, -4, 10), 0)
  assert.equal(popup.movedIndex(-1, 1, 0), -1)
})

test("a menu shows the options that apply to what was clicked", () => {
  const options = [{ label: "always" }, { label: "picked", visible: (client) => client.picked }]
  const labels = (client) => Array.from(popup.visibleOptions(options, client), (option) => option.label)

  assert.deepEqual(labels({ picked: true }), ["always", "picked"])
  assert.deepEqual(labels({ picked: false }), ["always"])
})

const files = ["OpenClients.qml", ...fs.readdirSync(path.join(root, "components")).map((file) => `components/${file}`)]
  .filter((file) => file.endsWith(".qml"))

// A window missing here would count as outside, and clicking it would close
// the open popup. VisualSnow is a decorative layer that takes no input.
test("every taskbar window is part of the taskbar", () => {
  for (const file of files.filter((name) => name !== "components/VisualSnow.qml")) {
    const qml = read(file)
    const windows = qml.match(/^\s*(PanelWindow|FloatingWindow|PopupWindow|PopupCard) \{/gm) || []
    const members = qml.match(/TaskbarMember \{/g) || []
    assert.equal(members.length, windows.length, `${file}: use TaskbarPopup or add a TaskbarMember for each window`)
  }
})

test("only the taskbar itself grabs focus", () => {
  const grabs = files.filter((file) => /HyprlandFocusGrab \{/.test(read(file)))
  assert.deepEqual(grabs, ["OpenClients.qml"])
  assert.equal(read("OpenClients.qml").match(/HyprlandFocusGrab \{/g).length, 1)
  assert.match(read("components/TraySlot.qml"), /triggerMode: "hover"/)
})

// Hyprland drops the focus grab when a layer turns Exclusive, which closes
// every popup. The sandbox compositor has no such grab.
test("no taskbar window asks for exclusive keyboard focus", () => {
  for (const file of files) assert.doesNotMatch(read(file), /WlrKeyboardFocus\.Exclusive/, file)
})
