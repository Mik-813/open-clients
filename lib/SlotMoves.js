.pragma library

// Nine window slots (SUPER + 1..9); slot 0 is the tray row (selected via SUPER + H / L, excluded from slot cycling; SUPER + SHIFT + 0 sends to it).
var MIN_SLOTS = 9
// Selection value meaning "the tray row is selected" (slot 0 in the UI).
var TRAY_SLOT = -2

// Hotkey number (1..9, 0) to slot index (0 = tray).
function slotIndexForNumber(number) {
  if (!isFinite(number) || Math.floor(number) !== number) return -1
  if (number === 0) return TRAY_SLOT
  return number >= 1 && number <= MIN_SLOTS ? number - 1 : -1
}

// Cycle over window slots 0..count-1 (wraps; tray is navigated separately).
function cyclePosition(current, direction, count) {
  count = Math.max(0, Number(count) || 0)
  if (!(count > 0)) return -1
  if (!(current >= 0 && current < count)) return direction < 0 ? count - 1 : 0
  return (current + (direction < 0 ? -1 : 1) + count) % count
}

// Wrapping cursor over `count` entries; -1 when there is nothing.
function cycleIndex(current, direction, count) {
  if (!(count > 0)) return -1
  if (!(current >= 0 && current < count)) return direction < 0 ? count - 1 : 0
  return (current + (direction < 0 ? -1 : 1) + count) % count
}

// Move whole slots living past `minimum` into the first empty slot below it
// (e.g. clients left in a removed 10th slot), then trim trailing empties.
function compactOverflow(sourceSlots, minimum, selected) {
  var slots = sourceSlots.map(function(slot) { return slot.slice() })
  minimum = minimum || MIN_SLOTS
  for (var i = minimum; i < slots.length; i++) {
    if (!slots[i].length) continue
    for (var j = 0; j < minimum && j < slots.length; j++) {
      if (slots[j].length) continue
      slots[j] = slots[i]
      slots[i] = []
      if (selected === i) selected = j
      break
    }
  }
  slots = trimTrailingEmptySlots(slots, minimum)
  if (selected !== TRAY_SLOT && selected >= slots.length) selected = slots.length - 1
  return { slots: slots, selected: selected }
}

function normalizeAddress(value) {
  var s = String(value || "").trim().toLowerCase()
  if (!s) return ""
  if (s.indexOf("0x") !== 0) s = "0x" + s
  return s
}

// While splitstack shows the bare desktop, a workspace's stack sits on
// "special:splitstack-<id>". The taskbar keeps treating those windows as
// members of workspace <id>.
function mapHiddenWorkspace(client) {
  var match = /^special:splitstack-(\d+)$/.exec(String(client.workspace && client.workspace.name))
  if (match) client.workspace = { id: Number(match[1]), name: match[1] }
  return client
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

// Window addresses in slot order, as sent to the layout. Anything that isn't a
// plain address is dropped because the result ends up in a Lua string.
function orderedAddresses(sourceSlots) {
  var out = []
  for (var i = 0; i < (sourceSlots || []).length; i++) {
    for (var j = 0; j < sourceSlots[i].length; j++) {
      var address = normalizeAddress(sourceSlots[i][j])
      if (/^0x[0-9a-f]+$/.test(address)) out.push(address)
    }
  }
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
    slots: removed ? trimTrailingEmptySlots(slots, MIN_SLOTS) : slots
  }
}

function trimTrailingEmptySlots(slots, minimumSlots) {
  var result = slots.map(function(slot) { return slot.slice() })
  var minimum = minimumSlots || MIN_SLOTS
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
  slots = trimTrailingEmptySlots(slots, MIN_SLOTS)

  var specialNumericSwap = preserveSelectionAndFocus && displaced
  return {
    ok: true,
    slots: slots,
    selectedSlot: specialNumericSwap ? selectedSlot : destination,
    focusAddress: specialNumericSwap ? displaced : ""
  }
}

// Place a client that is not currently in a slot (e.g. restored from tray)
// directly into `requested`, shifting any existing occupants into the nearest
// empty slots so nothing is overwritten or sent back to the tray.
function insertAt(sourceSlots, address, requested) {
  if (!isFinite(requested) || Math.floor(requested) !== requested || requested < 0)
    return { ok: false, error: "invalid slot" }
  var cleaned = removeClient(sourceSlots, address)
  var slots = cleaned.slots.map(function(slot) { return slot.slice() })
  while (slots.length <= requested) slots.push([])
  var displaced = slots[requested].slice()
  slots[requested] = [address]
  for (var d = 0; d < displaced.length; d++) {
    var empty = -1
    for (var i = 0; i < slots.length; i++) {
      if (!slots[i].length) { empty = i; break }
    }
    if (empty < 0) {
      empty = slots.length
      slots.push([])
    }
    slots[empty].push(displaced[d])
  }
  slots = trimTrailingEmptySlots(slots, MIN_SLOTS)
  return {
    ok: true,
    slots: slots,
    destination: requested
  }
}
