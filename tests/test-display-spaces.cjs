const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/DisplaySpaces.js", `file://${__dirname}/`), "utf8")
const D = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), D)
const plain = (v) => JSON.parse(JSON.stringify(v))

const spaces = [
  { id: 1, name: "Main", icon: "m" },
  { id: 3, name: "Work", icon: "w" },
  { id: 12, name: "Chat", icon: "c" },
]
const both = "0\tHDMI-A-1\tSamsung\n1\tDP-1\tAcer\n"
const unplugged = "0\tHDMI-A-1\tSamsung\n1\t\tAcer\n"

function tabs(options) {
  const ctx = { spaces, workspaces: [], merged: {}, monitor: "HDMI-A-1", block: 0, activeId: 1, ...options }
  ctx.blocks = D.parseBlocks(options.blocks || both)
  return plain(D.spacesFor(ctx))
}
const brief = (list) => list.map((s) => [s.id, s.name])

test("parseBlocks maps connected displays only and skips malformed lines", () => {
  assert.deepEqual(plain(D.parseBlocks(both)), { "HDMI-A-1": 0, "DP-1": 1 })
  assert.deepEqual(plain(D.parseBlocks(unplugged + "junk\nx\tDP-2\tDell\n")), { "HDMI-A-1": 0 })
  assert.deepEqual(plain(D.parseBlocks("")), {})
})

test("each display lists its own spaces plus its active workspace", () => {
  assert.deepEqual(brief(tabs({})), [[1, "Main"], [3, "Work"]])
  const second = tabs({ monitor: "DP-1", block: 1, activeId: 11 })
  assert.deepEqual(brief(second), [[11, ""], [12, "Chat"]])
  assert.equal(second[0].stored, false)
})

test("a renumbered workspace of an unplugged display keeps its saved name", () => {
  const list = tabs({
    blocks: unplugged,
    workspaces: [{ id: 1, monitor: "HDMI-A-1" }, { id: 2, monitor: "HDMI-A-1" }],
    merged: D.parseMerged("2\t12\tAcer\n"),
  })
  assert.deepEqual(brief(list), [[1, "Main"], [2, "Chat"], [3, "Work"]])
  assert.equal(list[1].storeId, 12)
  assert.equal(list[1].guest, false)
})

test("a renumbered workspace replaces the empty saved space whose id it took", () => {
  const list = tabs({
    blocks: unplugged,
    workspaces: [{ id: 3, monitor: "HDMI-A-1" }],
    merged: { 3: 12 },
  })
  assert.deepEqual(brief(list), [[1, "Main"], [3, "Chat"]])
})

test("a workspace that found no room is listed last as a guest", () => {
  const list = tabs({ blocks: unplugged, workspaces: [{ id: 12, monitor: "HDMI-A-1" }] })
  assert.deepEqual(brief(list), [[1, "Main"], [3, "Work"], [12, "Chat"]])
  assert.equal(list[2].guest, true)
})

test("nextFreeId stays inside the block", () => {
  assert.equal(D.nextFreeId(0, [1, 3, 11]), 2)
  assert.equal(D.nextFreeId(1, [1, 2, 11]), 12)
  assert.equal(D.nextFreeId(1, [11, 12, 13, 14, 15, 16, 17, 18, 19, 20]), 0)
})

test("tooltips and focusing use the display's own numbers", () => {
  const [unnamed, chat] = tabs({ monitor: "DP-1", block: 1, activeId: 11 })
  assert.equal(D.tooltipFor(unnamed), "Workspace 1 - SUPER + CTRL + 1")
  assert.equal(D.tooltipFor(chat), "Chat - SUPER + CTRL + 2")
  assert.equal(D.tooltipFor({ id: 20, name: "", guest: false }), "Workspace 10 - SUPER + CTRL + 0")
  assert.equal(D.focusExpression(chat, "DP-1", true), 'o.workspaces.focus(2, "DP-1")')
  assert.equal(D.focusExpression(chat, "DP-1", false), 'hl.dsp.focus({ workspace = "12" })')
  assert.equal(D.focusExpression({ id: 12, guest: true }, "HDMI-A-1", true), 'hl.dsp.focus({ workspace = "12" })')
})
