const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/SlotMoves.js", `file://${__dirname}/`), "utf8")
const context = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), context)

function assertSlots(actual, expected) {
  assert.deepEqual(JSON.parse(JSON.stringify(actual)), expected)
}

test("middle-click targets only the clicked client for closing, never the focused client", () => {
  const focused = "0xfocused"
  const clicked = "0xclicked"
  const before = [[focused], [clicked]]
  const result = context.removeClient(before, clicked)

  assert.equal(result.removed, true)
  assertSlots(result.slots, [[focused], []])
  assertSlots(before, [[focused], [clicked]])
  assert.deepEqual(JSON.parse(JSON.stringify(context.closeWindowCommand(clicked))), [
    "hyprctl", "dispatch", "hl.dsp.window.close({ window = 'address:0xclicked' })"
  ])
})

test("removing a client clears trailing empty slots but keeps the first ten", () => {
  const slots = Array.from({ length: 15 }, () => [])
  slots[0] = ["client-a"]
  slots[14] = ["client-b"]

  const removed = context.removeClient(slots, "client-b")

  assert.equal(removed.removed, true)
  assert.equal(removed.slots.length, 10)
  assertSlots(removed.slots[0], ["client-a"])
  assertSlots(slots[14], ["client-b"])
})

test("SUPER+SHIFT+number swaps, preserves selection, and focuses displaced client", () => {
  const before = [["client-a"], ["client-b"], []]
  const result = context.move(before, "client-a", 1, true, 2, true)

  assert.equal(result.ok, true)
  assertSlots(result.slots, [["client-b"], ["client-a"], []])
  assert.equal(result.selectedSlot, 2)
  assert.equal(result.focusAddress, "client-b")
  assertSlots(before, [["client-a"], ["client-b"], []])
})

test("SUPER+SHIFT+UP/DOWN swaps and selects destination without extra focus", () => {
  const result = context.move([["client-a"], ["client-b"], []], "client-a", 1, true, 0, false)

  assert.equal(result.ok, true)
  assertSlots(result.slots, [["client-b"], ["client-a"], []])
  assert.equal(result.selectedSlot, 1)
  assert.equal(result.focusAddress, "")
})

test("moving back down trims trailing empty slots but keeps the first ten", () => {
  const slots = Array.from({ length: 15 }, () => [])
  slots[0] = ["client-a"]
  const result = context.move(slots, "client-a", 2, true, 0, false)

  assert.equal(result.ok, true)
  assert.equal(result.slots.length, 10)
  assertSlots(result.slots.slice(0, 3), [[], [], ["client-a"]])
})

test("moving up preserves empty slots below a higher occupied slot", () => {
  const slots = Array.from({ length: 15 }, () => [])
  slots[0] = ["client-a"]
  slots[14] = ["client-b"]
  const result = context.move(slots, "client-a", 2, true, 0, false)

  assert.equal(result.ok, true)
  assert.equal(result.slots.length, 15)
  assertSlots(result.slots.slice(0, 3), [[], [], ["client-a"]])
  assertSlots(result.slots[14], ["client-b"])
})
