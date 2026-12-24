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

test("removeClient handles addresses without 0x prefix and mixed casing", () => {
  const slots = [["0x55a6d511ea60"], ["0x55a6d511ea70"]]
  const result = context.removeClient(slots, "55A6D511EA60")
  assert.equal(result.removed, true)
  assertSlots(result.slots, [[], ["0x55a6d511ea70"]])
})

test("closeWindowCommand normalizes addresses to 0x prefix and lowercase", () => {
  assert.deepEqual(JSON.parse(JSON.stringify(context.closeWindowCommand("55A6D511EA60"))), [
    "hyprctl", "dispatch", "hl.dsp.window.close({ window = 'address:0x55a6d511ea60' })"
  ])
})

test("removing a client clears trailing empty slots but keeps the first nine", () => {
  const slots = Array.from({ length: 15 }, () => [])
  slots[0] = ["client-a"]
  slots[14] = ["client-b"]

  const removed = context.removeClient(slots, "client-b")

  assert.equal(removed.removed, true)
  assert.equal(removed.slots.length, 9)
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

test("moving back down trims trailing empty slots but keeps the first nine", () => {
  const slots = Array.from({ length: 15 }, () => [])
  slots[0] = ["client-a"]
  const result = context.move(slots, "client-a", 2, true, 0, false)

  assert.equal(result.ok, true)
  assert.equal(result.slots.length, 9)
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

test("slotForAddress finds slot index normalizing casing and 0x prefix", () => {
  const slots = [["0x1111"], ["0x2222", "0x3333"], []]
  assert.equal(context.slotForAddress(slots, "0x1111"), 0)
  assert.equal(context.slotForAddress(slots, "2222"), 1)
  assert.equal(context.slotForAddress(slots, "0X3333"), 1)
  assert.equal(context.slotForAddress(slots, "0x9999"), -1)
  assert.equal(context.slotForAddress(slots, ""), -1)
})

test("occupiedSlotIndices returns only non-empty slot indices", () => {
  assertSlots(context.occupiedSlotIndices([["a"], [], ["b", "c"], []]), [0, 2])
  assertSlots(context.occupiedSlotIndices([]), [])
  assertSlots(context.occupiedSlotIndices(null), [])
})

test("cycleOccupied advances across occupied slots and wraps", () => {
  const slots = [["a"], [], ["b"], [], ["c"]]
  assert.equal(context.cycleOccupied(slots, 0, 1), 2)
  assert.equal(context.cycleOccupied(slots, 2, 1), 4)
  assert.equal(context.cycleOccupied(slots, 4, 1), 0)
  assert.equal(context.cycleOccupied(slots, 2, -1), 0)
  assert.equal(context.cycleOccupied(slots, 0, -1), 4)
})

test("cycleOccupied skips the pinned slot index", () => {
  const slots = [["a"], ["b"], ["c"]]
  assert.equal(context.cycleOccupied(slots, 0, 1, 1), 2)
  assert.equal(context.cycleOccupied(slots, 2, 1, 1), 0)
})

test("cycleOccupied returns -1 when nothing is selectable", () => {
  assert.equal(context.cycleOccupied([[], []], 0, 1), -1)
  assert.equal(context.cycleOccupied([["a"]], 0, 1, 0), -1)
})

test("cycleOccupied from an empty current slot jumps to the first or last occupied", () => {
  const slots = [[], ["a"], [], ["b"]]
  assert.equal(context.cycleOccupied(slots, 0, 1), 1)
  assert.equal(context.cycleOccupied(slots, 0, -1), 3)
})

test("slotIndexForNumber maps 1..9 to slots and 0 to the tray", () => {
  assert.equal(context.slotIndexForNumber(1), 0)
  assert.equal(context.slotIndexForNumber(9), 8)
  assert.equal(context.slotIndexForNumber(0), context.TRAY_SLOT)
  assert.equal(context.slotIndexForNumber(10), -1)
  assert.equal(context.slotIndexForNumber(1.5), -1)
  assert.equal(context.slotIndexForNumber(NaN), -1)
})

test("cyclePosition wraps across window slots and leaves the tray cleanly", () => {
  const T = context.TRAY_SLOT
  assert.equal(context.cyclePosition(8, 1, 9), 0)
  assert.equal(context.cyclePosition(0, -1, 9), 8)
  assert.equal(context.cyclePosition(T, 1, 9), 0)
  assert.equal(context.cyclePosition(T, -1, 9), 8)
  assert.equal(context.cyclePosition(3, 1, 9), 4)
  assert.equal(context.cyclePosition(0, 1, 0), -1)
})

test("cycleIndex wraps and starts at the ends", () => {
  assert.equal(context.cycleIndex(-1, 1, 3), 0)
  assert.equal(context.cycleIndex(-1, -1, 3), 2)
  assert.equal(context.cycleIndex(2, 1, 3), 0)
  assert.equal(context.cycleIndex(0, -1, 3), 2)
  assert.equal(context.cycleIndex(0, 1, 0), -1)
})

test("compactOverflow moves clients from a removed 10th slot into the nearest empty slot", () => {
  const slots = [["a"], [], ["b"], [], [], [], [], [], [], ["c", "d"]]
  const result = context.compactOverflow(slots, 9, 9)
  assertSlots(result.slots, [["a"], ["c", "d"], ["b"], [], [], [], [], [], []])
  assert.equal(result.selected, 1)
})

test("compactOverflow keeps overflow when all base slots are full", () => {
  const slots = [["1"], ["2"], ["3"], ["4"], ["5"], ["6"], ["7"], ["8"], ["9"], ["10"]]
  const result = context.compactOverflow(slots, 9, context.TRAY_SLOT)
  assert.equal(result.slots.length, 10)
  assert.equal(result.selected, context.TRAY_SLOT)
})

test("insertAt places a restored client into an empty requested slot", () => {
  const before = [["0x1"], [], ["0x3"], [], [], [], [], [], []]
  const result = context.insertAt(before, "0xparked", 4)
  assert.equal(result.ok, true)
  assert.equal(result.destination, 4)
  assertSlots(result.slots, [["0x1"], [], ["0x3"], [], ["0xparked"], [], [], [], []])
  assertSlots(before, [["0x1"], [], ["0x3"], [], [], [], [], [], []])
})

test("insertAt shifts an occupied slot's occupant into the nearest empty slot", () => {
  const before = [["0x1"], [], ["0x3"], [], [], [], [], [], []]
  const result = context.insertAt(before, "0xparked", 2)
  assert.equal(result.ok, true)
  assert.equal(result.destination, 2)
  assertSlots(result.slots, [["0x1"], ["0x3"], ["0xparked"], [], [], [], [], [], []])
})

test("insertAt appends an overflow slot when all nine slots are occupied", () => {
  const before = [["1"], ["2"], ["3"], ["4"], ["5"], ["6"], ["7"], ["8"], ["9"]]
  const result = context.insertAt(before, "parked", 3)
  assert.equal(result.ok, true)
  assert.equal(result.destination, 3)
  assertSlots(result.slots, [["1"], ["2"], ["3"], ["parked"], ["5"], ["6"], ["7"], ["8"], ["9"], ["4"]])
})

test("insertAt deduplicates existing occurrences and rejects invalid slot indices", () => {
  const dup = context.insertAt([["0xAA"], [], []], "0xaa", 2)
  assert.equal(dup.ok, true)
  assertSlots(dup.slots, [[], [], ["0xaa"]])
  assert.equal(context.insertAt([[]], "0x1", -1).ok, false)
  assert.equal(context.insertAt([[]], "0x1", context.TRAY_SLOT).ok, false)
})

test("mapHiddenWorkspace maps a hidden stack back to its workspace only", () => {
  const on = (id, name) => context.mapHiddenWorkspace({ address: "0x1", workspace: { id, name } }).workspace
  assertSlots(on(-98, "special:splitstack-11"), { id: 11, name: "11" })
  assertSlots(on(-97, "special:tray"), { id: -97, name: "special:tray" })
  assertSlots(on(2, "2"), { id: 2, name: "2" })
  assertSlots(context.mapHiddenWorkspace({ address: "0x1" }), { address: "0x1" })
})

test("orderedAddresses lists windows in slot order and drops anything unsafe", () => {
  assertSlots(context.orderedAddresses([["0xB"], [], ["a", "0xc"], ["0x1') evil"]]), ["0xb", "0xa", "0xc"])
  assertSlots(context.orderedAddresses(null), [])
})
