const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/ClientIcons.js", `file://${__dirname}/`), "utf8")
const icons = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), icons)

const plain = (value) => JSON.parse(JSON.stringify(value))
const lower = (address) => String(address).toLowerCase()

test("uses the cached icon of the client's class and initialClass", () => {
  const cache = { "foot|foot": { image: "/cache/my icons/foot#1.png" } }
  const entry = icons.iconEntry(cache, { class: "foot", initialClass: "foot" })

  assert.equal(icons.imageUrl(entry), "file:///cache/my%20icons/foot%231.png")
  assert.equal(icons.iconEntry(cache, { class: "foot", initialClass: "other" }), null)
  assert.equal(icons.iconEntry(cache, { class: "", initialClass: "" }), null)
  assert.equal(icons.iconEntry(cache, { class: "constructor", initialClass: "" }), null)
  assert.equal(icons.imageUrl(null), "")
})

test("a provisional client takes a cached icon only when its class has just one", () => {
  const client = { class: "Code", initialClass: "Code", provisional: true }
  const one = { "Code|code-url-handler": { image: "/a.png" } }
  const two = { ...one, "Code|code-insiders": { image: "/b.png" } }

  assert.equal(icons.iconEntry(one, client).image, "/a.png")
  assert.equal(icons.iconEntry(two, client), null)
  assert.equal(icons.iconEntry(one, { ...client, provisional: false }), null)
})

test("a refresh replaces what it searched and keeps the rest until it is searched too", () => {
  const entry = (image, kind = "automatic") => ({ image, kind })
  const shown = { "a|": entry("/a1"), "gone|": entry("/g1"), "new|": entry("/n1"), "pick|": entry("/p1", "picked") }
  const refreshed = icons.mergeIcons(shown, { "a|": entry("/a2"), "pick|": entry("/p1", "picked") },
    [{ class: "a" }, { class: "gone" }, { class: "pick" }], true)

  assert.deepEqual(plain(refreshed), {
    "a|": entry("/a2"), "new|": { ...entry("/n1"), outdated: true }, "pick|": entry("/p1", "picked")
  })
  const searched = icons.mergeIcons(refreshed, { "new|": entry("/n2") }, [{ class: "new" }], false)
  assert.deepEqual(plain(searched["new|"]), entry("/n2"))
  assert.equal(icons.mergeIcons(refreshed, {}, [{ class: "new" }], false)["new|"], undefined)
  assert.equal(icons.mergeIcons(shown, {}, [{ class: "a" }], false)["a|"].image, "/a1")
})

test("a client is searched again when its class, title or launcher changes", () => {
  const client = { address: "0x1", class: "app", initialClass: "app", title: "One", workspace: { id: 1 } }
  const record = (value, time, launcher) => icons.searchRecord(icons.searchRequest(value, launcher), time)
  const delay = (value, time, launcher) => icons.searchDelay(record(client, 1000), record(value, time, launcher), 500)

  assert.equal(icons.searchDelay(undefined, record(client, 1000), 500), 0)
  assert.equal(delay({ ...client, workspace: { id: 2 }, pid: 7 }, 9000), -1)
  assert.equal(delay({ ...client, title: "Two" }, 1100), 400)
  assert.equal(delay({ ...client, title: "Two" }, 1500), 0)
  assert.equal(delay({ ...client, title: "Two" }, 900), 0, "the clock was set back")
  assert.equal(delay({ ...client, class: "other" }, 1100), 0)
  assert.equal(delay(client, 1100, { icon: "app-icon" }), 0)
})

test("title updates keep the same object until a title changes", () => {
  const clients = [{ address: "0xA", title: "One" }, { address: "0xB", title: "Two" }]
  const first = icons.updatedTitles({}, clients, lower)

  assert.deepEqual(plain(first), { "0xa": "One", "0xb": "Two" })
  assert.equal(icons.updatedTitles(first, clients, lower), first)
  clients[1].title = "Three"
  assert.deepEqual(plain(icons.updatedTitles(first, clients, lower)), { "0xa": "One", "0xb": "Three" })
  assert.deepEqual(plain(icons.updatedTitles(first, clients.slice(0, 1), lower)), { "0xa": "One" })
})

test("pending launch correlation matches by StartupWMClass, appId, execBin, and safe fallback", () => {
  icons.resetState()
  const now = 100000

  icons.recordPendingLaunch({
    desktopId: "Discord.desktop",
    desktopPath: "/home/test/.local/share/applications/Discord.desktop",
    icon: "omarchy-discord",
    iconFile: "/icons/omarchy-discord.svg",
    startupWMClass: "chrome-discord.com__channels_@me-Default",
    startupWMClasses: ["chrome-discord.com__channels_@me-Default"],
    categories: []
  }, now)

  icons.recordPendingLaunch({
    desktopId: "cliamp.desktop",
    desktopPath: "/usr/share/applications/cliamp.desktop",
    icon: "cliamp",
    iconFile: "/icons/cliamp.svg",
    appId: "org.omarchy.cliamp",
    execBin: "cliamp",
    terminal: true,
    categories: ["ConsoleOnly"]
  }, now + 100)

  icons.recordPendingLaunch({
    desktopId: "opaque-tool.desktop",
    desktopPath: "/usr/share/applications/opaque-tool.desktop",
    icon: "opaque-tool",
    iconFile: "/icons/opaque-tool.svg",
    startupWMClass: "",
    startupWMClasses: [],
    appId: "",
    execBin: "launch-wrapper",
    terminal: false,
    categories: ["Utility"]
  }, now + 200)

  // Bare terminal window must NOT steal non-terminal opaque-tool pending launch.
  assert.equal(icons.matchPendingLaunch({ class: "foot", initialClass: "foot" }, now + 500, true), null)

  // Exact StartupWMClass match succeeds.
  const discordMatch = icons.matchPendingLaunch(
    { class: "chrome-discord.com__channels_@me-Default", initialClass: "chrome-discord.com__channels_@me-Default" },
    now + 500,
    true
  )
  assert.equal(discordMatch.desktopId, "Discord.desktop")

  // Exact appId match succeeds for Terminal=true TUI launched with --app-id.
  const tuiMatch = icons.matchPendingLaunch(
    { class: "org.omarchy.cliamp", initialClass: "org.omarchy.cliamp" },
    now + 600,
    true
  )
  assert.equal(tuiMatch.desktopId, "cliamp.desktop")

  // Unclaimed opaque-tool matches a newly opened non-terminal window once, then is consumed.
  const opaqueMatch = icons.matchPendingLaunch(
    { class: "WeirdCustomClass", initialClass: "WeirdCustomClass" },
    now + 700,
    true
  )
  assert.equal(opaqueMatch.desktopId, "opaque-tool.desktop")
  assert.equal(
    icons.matchPendingLaunch({ class: "AnotherWindow", initialClass: "AnotherWindow" }, now + 800, true),
    null
  )

  // Expired pending launches do not match.
  icons.recordPendingLaunch({
    desktopId: "stale.desktop",
    desktopPath: "/usr/share/applications/stale.desktop",
    icon: "stale",
    startupWMClasses: ["StaleApp"]
  }, now)
  assert.equal(icons.matchPendingLaunch({ class: "StaleApp", initialClass: "StaleApp" }, now + 20000, true), null)
})

test("PID attribution accepts direct apps and blocks browser/terminal hijacking", () => {
  // Direct desktop app launch (e.g., GitHub Copilot)
  assert.equal(
    icons.shouldAcceptPidAttribution(
      { class: "github", initialClass: "github" },
      {
        icon: "github",
        startupWMClasses: ["github"],
        execBin: "github",
        categories: [],
        directPid: true,
        launcherAlive: true,
        launcherSameComm: true,
        inheritedViaShellOrTerminal: false
      }
    ),
    true
  )

  // Chrome browser process hosting a Discord webapp must NOT attribute google-chrome.desktop to Discord
  const chromeProbe = {
    icon: "google-chrome",
    startupWMClasses: ["Google-chrome", "google-chrome"],
    execBin: "google-chrome-stable",
    categories: ["Network", "WebBrowser"],
    directPid: true,
    launcherAlive: true,
    launcherSameComm: true,
    inheritedViaShellOrTerminal: false
  }
  assert.equal(
    icons.shouldAcceptPidAttribution(
      { class: "chrome-discord.com__channels_@me-Default", initialClass: "chrome-discord.com__channels_@me-Default" },
      chromeProbe
    ),
    false
  )
  assert.equal(
    icons.shouldAcceptPidAttribution(
      { class: "google-chrome", initialClass: "google-chrome" },
      chromeProbe
    ),
    true
  )

  // App launched inside a shell/terminal must NOT inherit foot.desktop
  assert.equal(
    icons.shouldAcceptPidAttribution(
      { class: "mpv", initialClass: "mpv" },
      {
        icon: "foot",
        startupWMClasses: ["foot"],
        execBin: "foot",
        categories: ["System", "TerminalEmulator"],
        directPid: false,
        launcherAlive: true,
        launcherSameComm: false,
        inheritedViaShellOrTerminal: true
      }
    ),
    false
  )

  // Unrelated child GUI spawned by a still-running editor must NOT inherit the editor's icon
  assert.equal(
    icons.shouldAcceptPidAttribution(
      { class: "zenity", initialClass: "zenity" },
      {
        icon: "vscode",
        startupWMClasses: ["com.microsoft.VSCode", "Code"],
        execBin: "code",
        categories: ["Development", "IDE"],
        directPid: false,
        launcherAlive: true,
        launcherSameComm: false,
        inheritedViaShellOrTerminal: false
      }
    ),
    false
  )

  // Wrapper script launcher that already exited (launcherAlive=false) -> accept!
  assert.equal(
    icons.shouldAcceptPidAttribution(
      { class: "CustomGameWindow", initialClass: "CustomGameWindow" },
      {
        icon: "custom-game",
        startupWMClasses: [],
        execBin: "game-wrapper",
        categories: ["Game"],
        directPid: false,
        launcherAlive: false,
        launcherSameComm: false,
        inheritedViaShellOrTerminal: false
      }
    ),
    true
  )
})
