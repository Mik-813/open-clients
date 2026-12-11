const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/PlayerSource.js", `file://${__dirname}/`), "utf8")
const P = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), P)

const chromium = (trackTitle) => ({
  dbusName: "org.mpris.MediaPlayer2.chromium.instance3879",
  identity: "Chromium",
  desktopEntry: "",
  trackTitle,
})
const youtube = { address: "0xa", pid: 3879, class: "chromium", title: "Echo (JubyPhonic) Lyrics - YouTube - Chromium" }
const gemini = { address: "0xb", pid: 3879, class: "chrome-gemini.google.com__-Default", title: "Some chat - Google Gemini" }
const foot = { address: "0xc", pid: 27350, class: "foot", title: "mik@host:~" }

test("pid is parsed from the bus name", () => {
  assert.equal(P.pidFromBusName("org.mpris.MediaPlayer2.chromium.instance3879"), 3879)
  assert.equal(P.pidFromBusName("org.mpris.MediaPlayer2.firefox.instance_1_42"), 1)
  assert.equal(P.pidFromBusName("org.mpris.MediaPlayer2.spotify"), -1)
})

test("title match ignores case, punctuation and repeated spaces", () => {
  assert.ok(P.titleMatches(youtube.title, "Echo (JubyPhonic)  Lyrics"))
  assert.ok(P.titleMatches("Song \u2014 Artist - YouTube", "song - artist"))
  assert.ok(!P.titleMatches(gemini.title, "Echo (JubyPhonic)  Lyrics"))
  assert.ok(!P.titleMatches("Echoes", "Echo"))
})

test("two windows of the same browser: the one showing the track wins", () => {
  assert.equal(P.pick(chromium("Echo (JubyPhonic)  Lyrics"), [gemini, foot, youtube]).address, "0xa")
})

test("music tab in the background: no guess", () => {
  const other = { ...youtube, title: "New Tab - Chromium" }
  assert.equal(P.pick(chromium("Echo (JubyPhonic)  Lyrics"), [gemini, other, foot]), null)
})

test("two windows both showing the track: no guess", () => {
  assert.equal(P.pick(chromium("Echo"), [youtube, { ...youtube, address: "0xd" }]), null)
})

test("only window of the app is used even when the title differs", () => {
  const spotify = { address: "0xe", pid: 99, class: "Spotify", title: "Spotify Premium" }
  const player = { dbusName: "org.mpris.MediaPlayer2.spotify", identity: "Spotify", trackTitle: "Song" }
  assert.equal(P.pick(player, [foot, spotify]).address, "0xe")
})

test("no matching app: null", () => {
  assert.equal(P.pick(chromium("x"), [foot]), null)
  assert.equal(P.pick(null, [foot]), null)
})
