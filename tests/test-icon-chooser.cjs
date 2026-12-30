const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/IconChooser.js", `file://${__dirname}/`), "utf8")
const chooser = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), chooser)

const plain = (value) => JSON.parse(JSON.stringify(value))
const output = (...names) => JSON.stringify({ candidates: names.map((name) => ({ name })) })

test("shows the candidates of the latest request in the finder's order", () => {
  const search = chooser.newSearch()
  const request = { class: "foot" }

  assert.equal(chooser.want(search, request), request)
  assert.deepEqual(plain(chooser.finish(search, output("foot", "terminal"))),
    { current: true, candidates: [{ name: "foot" }, { name: "terminal" }], next: null })
})

test("a chooser opened for another client ignores the first client's results", () => {
  const search = chooser.newSearch()
  const second = { class: "second" }
  chooser.want(search, { class: "first" })

  assert.equal(chooser.want(search, { class: "skipped" }), null)
  assert.equal(chooser.want(search, second), null)

  const stale = chooser.finish(search, output("first"))
  assert.equal(stale.current, false)
  assert.equal(stale.candidates, null)
  assert.equal(stale.next, second)
  assert.deepEqual(plain(chooser.finish(search, output("second")).candidates), [{ name: "second" }])
})

test("a closed chooser ignores its results, also when reopened for the same client", () => {
  const search = chooser.newSearch()
  chooser.want(search, { class: "foot" })
  chooser.want(search, null)
  assert.deepEqual(plain(chooser.finish(search, output("foot"))), { current: false, candidates: null, next: null })

  const reopened = { class: "foot" }
  chooser.want(search, { class: "foot" })
  chooser.want(search, null)
  chooser.want(search, reopened)
  assert.equal(chooser.finish(search, output("foot")).next, reopened)
})

test("tells a failed search from one without results", () => {
  for (const [raw, expected] of [["", null], ["{}", null], [output(), []]]) {
    const search = chooser.newSearch()
    chooser.want(search, {})
    assert.deepEqual(plain(chooser.finish(search, raw).candidates), expected)
  }
})
