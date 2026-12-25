const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/SnowState.js", `file://${__dirname}/`), "utf8")
const S = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), S)
const plain = (v) => JSON.parse(JSON.stringify(v))

test("parseState always enables visual snow at startup even if saved file had enabled:false", () => {
  const state = plain(S.parseState(JSON.stringify({
    enabled: false,
    intensity: 0.095,
    grain: 6,
    fps: 60,
    mono: true,
  })))
  assert.equal(state.enabled, true)
  assert.deepEqual(state.settings, { intensity: 0.095, grain: 6, fps: 60, mono: true })
})

test("parseState clamps out-of-range values and falls back on malformed JSON", () => {
  const clamped = plain(S.parseState(JSON.stringify({
    intensity: 2.5,
    grain: 0,
    fps: 999,
    mono: "color",
  })))
  assert.equal(clamped.enabled, true)
  assert.deepEqual(clamped.settings, { intensity: 0.5, grain: 1, fps: 60, mono: false })

  const fallback = plain(S.parseState("{not-json"))
  assert.equal(fallback.enabled, true)
  assert.deepEqual(fallback.settings, plain(S.DEFAULTS))
})

test("serializeSettings omits enabled so session toggles never disable next startup", () => {
  const json = S.serializeSettings({ enabled: false, intensity: 0.095, grain: 6, fps: 60, mono: true })
  const parsed = JSON.parse(json)
  assert.equal("enabled" in parsed, false)
  assert.deepEqual(parsed, { intensity: 0.095, grain: 6, fps: 60, mono: true })
})

test("normalizeBool handles string forms used over IPC", () => {
  assert.equal(S.normalizeBool("false"), false)
  assert.equal(S.normalizeBool("0"), false)
  assert.equal(S.normalizeBool("off"), false)
  assert.equal(S.normalizeBool("color"), false)
  assert.equal(S.normalizeBool("true"), true)
  assert.equal(S.normalizeBool("1"), true)
})

test("luaSetCall quotes the module path and normalizes settings", () => {
  const call = S.luaSetCall("/home/o'neil/a\\b.lua", { intensity: 9, grain: 3, fps: "30", mono: "color" })
  assert.ok(call.includes("dofile('/home/o\\'neil/a\\\\b.lua')"))
  assert.ok(call.includes("{ intensity = 0.5, grain = 3, fps = 30, mono = false }"))
})
