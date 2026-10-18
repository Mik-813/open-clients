const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/ClientIcons.js", `file://${__dirname}/`), "utf8")
const icons = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), icons)

test("resolves and caches application icons by client class", () => {
  const entries = [{ id: "org.example.Editor.desktop", name: "Editor", icon: "editor-icon" }]
  let lookups = 0
  const resolve = (name) => { lookups++; return `image://${name}` }
  const client = { class: "org.example.editor", initialClass: "other" }

  assert.equal(icons.sourceFor(client, entries, resolve), "image://editor-icon")
  const lookupsAfterResolution = lookups
  assert.equal(icons.sourceFor(client, entries, resolve), "image://editor-icon")
  assert.equal(lookups, lookupsAfterResolution)
})

test("matches desktop entries by case-insensitive ID, name, and icon aliases", () => {
  const entries = [{ id: "YouTube.desktop", name: "YouTube", icon: "youtube" }]
  const resolve = (name) => name === "youtube" ? "/usr/share/icons/hicolor/256x256/apps/youtube.png" : ""

  assert.equal(icons.sourceFor({ class: "youtube-app", initialClass: "" }, entries, resolve),
    "/usr/share/icons/hicolor/256x256/apps/youtube.png")
})

test("prefers the shortest matching desktop icon identifier", () => {
  const entries = [
    { id: "com.github.PintaProject.Pinta.desktop", name: "Pinta", icon: "com.github.PintaProject.Pinta" },
    { id: "github-copilot.desktop", name: "GitHub Copilot", icon: "github" }
  ]
  const resolve = (name) => `/icons/${name}.png`

  assert.equal(icons.sourceFor({ class: "github-copilot", initialClass: "" }, entries, resolve),
    "/icons/github.png")
})

test("tries normalized app ID variations before generic fallbacks", () => {
  const calls = []
  const resolve = (name) => {
    calls.push(name)
    return name === "youtube" ? "/usr/share/icons/hicolor/48x48/apps/youtube.png" : ""
  }

  assert.equal(icons.sourceFor({ class: "org.chromium.youtube", initialClass: "" }, [], resolve),
    "/usr/share/icons/hicolor/48x48/apps/youtube.png")
  assert.ok(calls.includes("youtube"))
})

test("keeps cropped icon sources in the class cache across client snapshots", () => {
  const client = { class: "zed", initialClass: "zed" }
  const entries = [{ id: "zed.desktop", name: "Zed", icon: "zed" }]
  const resolve = (name) => `/icons/${name}.png`

  const original = icons.sourceFor(client, entries, resolve)
  icons.setCropped(client, original, "/cache/zed-cropped.png")

  assert.equal(icons.sourceFor(client, entries, resolve), "/cache/zed-cropped.png")
})

test("normalizes local icon sources and builds crop-cache commands", () => {
  const home = "/home/test"
  const sourcePath = "/usr/share/icons/editor.png"

  assert.equal(icons.localPath("file:///usr/share/icons/editor.png"), sourcePath)
  assert.equal(icons.localPath("application-icon"), "")
  assert.equal(icons.shouldCrop(sourcePath, home), true)
  assert.equal(icons.shouldCrop(`${home}/.cache/omarchy/open-clients/icons/cached.png`, home), false)
  assert.deepEqual(JSON.parse(JSON.stringify(icons.cropCommand(sourcePath, home))), [
    `${home}/.config/omarchy/plugins/mik.open-clients/scripts/crop-icon.py`,
    sourcePath,
    icons.cachedPath(sourcePath, home)
  ])
})
