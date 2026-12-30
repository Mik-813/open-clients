const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/IconMenu.js", `file://${__dirname}/`), "utf8")
const menu = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), menu)

const plain = (value) => JSON.parse(JSON.stringify(value))
const output = (...names) => JSON.stringify({ candidates: names.map((name) => ({ name })) })

test("shows the candidates of the latest request in the finder's order", () => {
  const search = menu.newSearch()
  const request = { class: "foot" }

  assert.equal(menu.want(search, request), request)
  assert.deepEqual(plain(menu.finish(search, output("foot", "terminal"))),
    { current: true, candidates: [{ name: "foot" }, { name: "terminal" }], next: null })
})

test("a menu opened for another client ignores the first client's results", () => {
  const search = menu.newSearch()
  const second = { class: "second" }
  menu.want(search, { class: "first" })

  assert.equal(menu.want(search, { class: "skipped" }), null)
  assert.equal(menu.want(search, second), null)

  const stale = menu.finish(search, output("first"))
  assert.equal(stale.current, false)
  assert.equal(stale.candidates, null)
  assert.equal(stale.next, second)
  assert.deepEqual(plain(menu.finish(search, output("second")).candidates), [{ name: "second" }])
})

test("a closed menu ignores its results, also when reopened for the same client", () => {
  const search = menu.newSearch()
  menu.want(search, { class: "foot" })
  menu.want(search, null)
  assert.deepEqual(plain(menu.finish(search, output("foot"))), { current: false, candidates: null, next: null })

  const reopened = { class: "foot" }
  menu.want(search, { class: "foot" })
  menu.want(search, null)
  menu.want(search, reopened)
  assert.equal(menu.finish(search, output("foot")).next, reopened)
})

test("tells a failed search from one without results", () => {
  for (const [raw, expected] of [["", null], ["{}", null], [output(), []]]) {
    const search = menu.newSearch()
    menu.want(search, {})
    assert.deepEqual(plain(menu.finish(search, raw).candidates), expected)
  }
})

test("keeps the menu on the screen", () => {
  assert.equal(menu.menuTop(200, 100, 800, 8), 200)
  assert.equal(menu.menuTop(780, 400, 800, 8), 392)
  assert.equal(menu.menuTop(780, 900, 800, 8), 8)
})

test("the keyboard selection stays inside the list", () => {
  assert.equal(menu.movedIndex(0, 4, 10), 4)
  assert.equal(menu.movedIndex(8, 4, 10), 9)
  assert.equal(menu.movedIndex(1, -4, 10), 0)
  assert.equal(menu.movedIndex(-1, 1, 0), -1)
})

// Hyprland drops the menu's focus grab when its layer turns Exclusive, and a
// dropped grab closes the menu. The sandbox compositor has no such grab.
test("the menu never asks for exclusive keyboard focus", () => {
  const qml = fs.readFileSync(new URL("../components/IconMenu.qml", `file://${__dirname}/`), "utf8")

  assert.match(qml, /WlrKeyboardFocus\.OnDemand/)
  assert.doesNotMatch(qml, /WlrKeyboardFocus\.Exclusive/)
})
