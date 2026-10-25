.pragma library

function normalizeAddress(value) {
  var s = String(value || "").trim().toLowerCase()
  if (!s) return ""
  if (s.indexOf("0x") !== 0) s = "0x" + s
  return s
}

function closeWindowCommand(address) {
  var addr = normalizeAddress(address)
  return ["hyprctl", "dispatch", "hl.dsp.window.close({ window = 'address:" + addr + "' })"]
}

function slotForAddress(sourceSlots, address) {
  var target = normalizeAddress(address)
  if (!target || !sourceSlots) return -1
  for (var i = 0; i < sourceSlots.length; i++) {
    for (var j = 0; j < sourceSlots[i].length; j++) {
      if (normalizeAddress(sourceSlots[i][j]) === target) return i
    }
  }
  return -1
}

function occupiedSlotIndices(sourceSlots) {
  var out = []
  if (!sourceSlots) return out
  for (var i = 0; i < sourceSlots.length; i++)
    if (sourceSlots[i] && sourceSlots[i].length) out.push(i)
  return out
}

// Cycle through occupied slots with wraparound, optionally skipping one index
// (used to skip the pinned slot). Returns -1 when nothing is cyclable.
function cycleOccupied(sourceSlots, current, direction, skipIndex) {
  var occupied = occupiedSlotIndices(sourceSlots).filter(function(i) {
    return i !== skipIndex
  })
  if (!occupied.length) return -1
  var position = occupied.indexOf(current)
  if (position < 0) return direction < 0 ? occupied[occupied.length - 1] : occupied[0]
  var next = (position + (direction < 0 ? -1 : 1) + occupied.length) % occupied.length
  return occupied[next]
}

function removeClient(sourceSlots, address) {
  var slots = sourceSlots.map(function(slot) { return slot.slice() })
  var target = normalizeAddress(address)
  var removed = false
  for (var i = 0; i < slots.length; i++) {
    var index = -1
    for (var j = 0; j < slots[i].length; j++) {
      if (normalizeAddress(slots[i][j]) === target) {
        index = j
        break
      }
    }
    if (index < 0) continue
    slots[i].splice(index, 1)
    removed = true
    break
  }
  return {
    removed: removed,
    slots: removed ? trimTrailingEmptySlots(slots, 10) : slots
  }
}

function trimTrailingEmptySlots(slots, minimumSlots) {
  var result = slots.map(function(slot) { return slot.slice() })
  var minimum = minimumSlots || 10
  while (result.length > minimum && !result[result.length - 1].length) result.pop()
  return result
}

function move(sourceSlots, address, requested, swapOccupied, selectedSlot, preserveSelectionAndFocus) {
  if (requested < 0) return { ok: false, error: "invalid slot" }
  var slots = sourceSlots.map(function(slot) { return slot.slice() })
  var target = normalizeAddress(address)
  var source = -1
  var sourceIndex = -1
  for (var i = 0; i < slots.length; i++) {
    for (var j = 0; j < slots[i].length; j++) {
      if (normalizeAddress(slots[i][j]) === target) {
        source = i
        sourceIndex = j
        break
      }
    }
    if (source >= 0) break
  }
  if (source < 0) return { ok: false, error: "client unavailable" }

  var destination = requested
  while (slots.length <= destination) slots.push([])
  if (destination !== source && slots[destination].length && !swapOccupied) {
    destination = -1
    for (var empty = 0; empty < slots.length; empty++) {
      if (!slots[empty].length) {
        destination = empty
        break
      }
    }
    if (destination < 0) {
      destination = slots.length
      slots.push([])
    }
  }

  slots[source].splice(sourceIndex, 1)
  var displaced = ""
  if (destination !== source && swapOccupied && slots[destination].length) {
    displaced = slots[destination].shift()
    slots[source].push(displaced)
  }
  slots[destination].push(address)
  slots = trimTrailingEmptySlots(slots, 10)

  var specialNumericSwap = preserveSelectionAndFocus && displaced
  return {
    ok: true,
    slots: slots,
    selectedSlot: specialNumericSwap ? selectedSlot : destination,
    focusAddress: specialNumericSwap ? displaced : ""
  }
}
