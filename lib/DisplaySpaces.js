.pragma library

// Omarchy gives every display a block of ten Hyprland workspace ids (1-10,
// 11-20, ...), so workspace n of a display is id block * 10 + n.
var SLOTS = 10

function blockOf(id) { return Math.floor((id - 1) / SLOTS) }
function slotOf(id) { return (id - 1) % SLOTS + 1 }

// "block<TAB>connector<TAB>identity" lines; the connector is empty while the
// display is unplugged. Returns connector -> block.
function parseBlocks(raw) {
  var blocks = {}
  String(raw || "").split("\n").forEach(function(line) {
    var f = line.split("\t")
    if (f.length >= 3 && /^\d+$/.test(f[0]) && f[1]) blocks[f[1]] = Number(f[0])
  })
  return blocks
}

// "current id<TAB>original id<TAB>identity" lines, for workspaces renumbered
// into another display's block while their own is unplugged.
function parseMerged(raw) {
  var merged = {}
  String(raw || "").split("\n").forEach(function(line) {
    var f = line.split("\t")
    if (f.length >= 3 && /^\d+$/.test(f[0]) && /^\d+$/.test(f[1])) merged[f[0]] = Number(f[1])
  })
  return merged
}

// Tabs of one display. `id` is the live workspace, `storeId` the id its name
// and icon are saved under. ctx: { spaces, workspaces: [{ id, monitor }],
// blocks, merged, monitor, block, activeId }
function spacesFor(ctx) {
  var out = []
  var seen = {}
  var connected = {}
  for (var name in ctx.blocks) connected[ctx.blocks[name]] = true

  function add(id, storeId) {
    if (seen[id]) return
    seen[id] = true
    var saved = ctx.spaces.filter(function(s) { return s.id === storeId })[0]
    out.push({
      id: id,
      storeId: storeId,
      name: saved ? saved.name : "",
      icon: saved ? saved.icon : "",
      stored: !!saved,
      guest: blockOf(id) !== ctx.block
    })
  }

  // Borrowed workspaces first: one may sit on the id of an own saved space.
  ctx.workspaces.forEach(function(ws) {
    if (!(ws.id > 0) || ws.monitor !== ctx.monitor) return
    var own = blockOf(ws.id) === ctx.block
    if (ctx.merged[ws.id]) add(ws.id, ctx.merged[ws.id])
    else if (!own && !connected[blockOf(ws.id)]) add(ws.id, ws.id)
  })
  ctx.spaces.forEach(function(s) { if (blockOf(s.id) === ctx.block) add(s.id, s.id) })
  if (ctx.activeId > 0) add(ctx.activeId, ctx.activeId)

  return out.sort(function(a, b) { return (a.guest - b.guest) || (a.id - b.id) })
}

// Lowest unused workspace id of a block, 0 when all ten are taken.
function nextFreeId(block, usedIds) {
  for (var id = block * SLOTS + 1; id <= (block + 1) * SLOTS; id++)
    if (usedIds.indexOf(id) === -1) return id
  return 0
}

function tooltipFor(space) {
  var label = space.name || ("Workspace " + slotOf(space.id))
  if (space.guest) return label + " - from another display, no shortcut"
  return label + " - SUPER + CTRL + " + (slotOf(space.id) % 10)
}

// Lua dispatcher that shows a space on its display. Guests, and displays Omarchy
// has not mapped, are focused by plain workspace id.
function focusExpression(space, monitor, mapped) {
  if (space.guest || !mapped) return "hl.dsp.focus({ workspace = \"" + space.id + "\" })"
  return "o.workspaces.focus(" + slotOf(space.id) + ", " + JSON.stringify(monitor) + ")"
}
