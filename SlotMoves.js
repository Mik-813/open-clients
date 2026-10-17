.pragma library

function previousOccupiedSlot(oldSlots, nextSlots) {
  var nextAddresses = ({})
  for (var slot = 0; slot < nextSlots.length; slot++)
    for (var index = 0; index < nextSlots[slot].length; index++)
      nextAddresses[nextSlots[slot][index]] = slot

  for (var closedSlot = 0; closedSlot < oldSlots.length; closedSlot++) {
    var removed = oldSlots[closedSlot].some(function(address) { return nextAddresses[address] === undefined })
    if (!removed) continue
    for (var offset = 1; offset <= oldSlots.length; offset++) {
      var previous = (closedSlot - offset + oldSlots.length) % oldSlots.length
      if (nextSlots[previous] && nextSlots[previous].length)
        return { slot: previous, address: nextSlots[previous][0] }
    }
    return null
  }
  return null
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
  var source = -1
  for (var i = 0; i < slots.length; i++) {
    if (slots[i].indexOf(address) >= 0) {
      source = i
      break
    }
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

  slots[source].splice(slots[source].indexOf(address), 1)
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
