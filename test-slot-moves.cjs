const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("./SlotMoves.js", `file://${__dirname}/`), "utf8")
const context = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), context)

function assertSlots(actual, expected) {
  assert.deepEqual(JSON.parse(JSON.stringify(actual)), expected)
}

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

test("closing a client focuses the previous occupied slot", () => {
  const result = context.previousOccupiedSlot(
    [["client-a"], [], ["client-c"], ["client-d"]],
    [["client-a"], [], [], ["client-d"]]
  )

  assert.deepEqual(JSON.parse(JSON.stringify(result)), { slot: 0, address: "client-a" })
})

test("closing the last client does not focus another window", () => {
  const result = context.previousOccupiedSlot([["client-a"]], [[]])
  assert.equal(result, null)
})
