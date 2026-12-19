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

test("retries resolving fallback icons on client title update and caches the resolved icon", () => {
  const client = { class: "webapp-custom", initialClass: "", title: "New Tab - Chromium" }
  const entries = []
  let lookups = 0
  const resolve = (name) => {
    lookups++
    if (name === "google-gemini") return "/usr/share/icons/hicolor/512x512/apps/google-gemini.png"
    return ""
  }

  // 1. Initial lookup with unmatching title: falls back to default icon
  const initialIcon = icons.sourceFor(client, entries, resolve)
  assert.equal(initialIcon, "image://icon/application-x-executable")

  // 2. Client title updates to Gemini
  client.title = "Gemini"
  const resolvedIcon = icons.sourceFor(client, entries, resolve)
  assert.equal(resolvedIcon, "/usr/share/icons/hicolor/512x512/apps/google-gemini.png")

  // 3. Subsequent calls return cached resolved icon without re-searching
  const lookupsAfterResolved = lookups
  const cachedIcon = icons.sourceFor(client, entries, resolve)
  assert.equal(cachedIcon, "/usr/share/icons/hicolor/512x512/apps/google-gemini.png")
  assert.equal(lookups, lookupsAfterResolved)
})


test("generic tokens like 'google' do not partially match unrelated desktop entries", () => {
  const entries = [{ id: "Google Maps.desktop", name: "Google Maps", icon: "google-maps" }]
  const resolve = (name) => {
    if (name === "google-maps") return "/icons/google-maps.png"
    if (name === "gemini") return "/icons/gemini.png"
    return ""
  }
  const gemini = { class: "chrome-gemini.google.com__-Default", initialClass: "chrome-gemini.google.com__-Default",
    title: "Chat - Google Gemini" }
  assert.equal(icons.sourceFor(gemini, entries, resolve), "/icons/gemini.png")

  const maps = { class: "chrome-maps.google.com__-Default", initialClass: "chrome-maps.google.com__-Default", title: "Google Maps" }
  assert.equal(icons.sourceFor(maps, entries, resolve), "/icons/google-maps.png")
})

test("desktop entry icon has highest priority and overwrites cached and cropped icons", () => {
  icons.resetState()
  const client = { class: "MyApp", initialClass: "my-app-init", title: "My App" }
  const entries = [{ id: "myapp.desktop", name: "MyApp", icon: "heuristic-icon" }]
  const resolve = (name) => `/icons/${name}.png`

  // First, heuristic resolution + crop populates both iconCache and croppedByKey.
  const heuristic = icons.sourceFor(client, entries, resolve)
  assert.equal(heuristic, "/icons/heuristic-icon.png")
  assert.equal(icons.setCropped(client, heuristic, "/cache/heuristic-cropped.png"), true)
  assert.equal(icons.sourceFor(client, entries, resolve), "/cache/heuristic-cropped.png")

  // Now the .desktop launch provides the authoritative icon -> overwrites cache & crop immediately.
  assert.equal(
    icons.setDesktopIcon(client, "desktop-brand", {
      iconFile: "/usr/share/icons/hicolor/scalable/apps/desktop-brand.svg",
      desktopId: "myapp-custom.desktop",
      desktopPath: "/home/test/.local/share/applications/myapp-custom.desktop",
      updatedAt: 1700000000000
    }),
    true
  )
  assert.equal(
    icons.sourceFor(client, entries, resolve),
    "/usr/share/icons/hicolor/scalable/apps/desktop-brand.svg"
  )

  // Subsequent cropping of the desktop icon is retained until overwritten again.
  assert.equal(
    icons.setCropped(client, "/usr/share/icons/hicolor/scalable/apps/desktop-brand.svg", "/cache/desktop-cropped.png"),
    true
  )
  assert.equal(icons.sourceFor(client, entries, resolve), "/cache/desktop-cropped.png")

  // Re-launching from a different .desktop entry overwrites again (and invalidates old crop).
  assert.equal(
    icons.setDesktopIcon(client, "/opt/custom/new-icon.png", {
      desktopId: "myapp-v2.desktop",
      updatedAt: 1700000005000
    }),
    true
  )
  assert.equal(icons.sourceFor(client, entries, resolve), "/opt/custom/new-icon.png")
})

test("desktop icons persist via export/load and survive restart without clobbering newer in-memory bindings", () => {
  icons.resetState()
  const client = { class: "Discord", initialClass: "chrome-discord.com__channels_@me-Default" }
  icons.setDesktopIcon(client, "omarchy-discord", {
    iconFile: "/home/test/.local/share/icons/hicolor/scalable/apps/omarchy-discord.svg",
    desktopId: "Discord.desktop",
    desktopPath: "/home/test/.local/share/applications/Discord.desktop",
    updatedAt: 1700000001000
  })

  const serialized = icons.exportDesktopIcons()
  const parsed = JSON.parse(serialized)
  assert.equal(parsed.version, 1)
  assert.equal(parsed.icons["Discord|chrome-discord.com__channels_@me-Default"].icon, "omarchy-discord")

  // Simulate fresh shell startup where an early launch arrived before disk load finished.
  icons.resetState()
  icons.setDesktopIcon({ class: "FreshApp", initialClass: "fresh-init" }, "fresh-icon", {
    iconFile: "/icons/fresh-icon.png",
    desktopId: "fresh.desktop",
    updatedAt: 1700000009000
  })
  // Also pre-record an updated entry for Discord before disk load finishes: disk must not overwrite it.
  icons.setDesktopIcon(client, "newer-discord", {
    iconFile: "/icons/newer-discord.png",
    desktopId: "Discord2.desktop",
    updatedAt: 1700000010000
  })

  icons.loadDesktopIcons(serialized)
  assert.equal(icons.sourceFor(client, [], () => ""), "/icons/newer-discord.png")
  assert.equal(icons.sourceFor({ class: "FreshApp", initialClass: "fresh-init" }, [], () => ""), "/icons/fresh-icon.png")

  // Full cold reload picks up the persisted icon directly.
  icons.resetState()
  assert.equal(icons.loadDesktopIcons(serialized), 1)
  assert.equal(
    icons.sourceFor(client, [], () => ""),
    "/home/test/.local/share/icons/hicolor/scalable/apps/omarchy-discord.svg"
  )
})

test("broken persisted iconFile falls back to theme lookup of the stored desktop icon name", () => {
  icons.resetState()
  const client = { class: "AppImageTool", initialClass: "AppImageTool" }
  icons.setDesktopIcon(client, "my-tool", {
    iconFile: "/tmp/.mount_old/my-tool.png",
    desktopId: "my-tool.desktop"
  })
  const resolve = (name) => name === "my-tool" ? "/usr/share/icons/hicolor/256x256/apps/my-tool.png" : ""

  assert.equal(icons.sourceFor(client, [], resolve), "/tmp/.mount_old/my-tool.png")
  assert.equal(icons.markBrokenFile("/tmp/.mount_old/my-tool.png"), true)
  assert.equal(icons.sourceFor(client, [], resolve), "/usr/share/icons/hicolor/256x256/apps/my-tool.png")
})

test("clearDesktopIcon removes persisted binding and falls back to heuristic search", () => {
  icons.resetState()
  const client = { class: "zed", initialClass: "zed" }
  const entries = [{ id: "zed.desktop", name: "Zed", icon: "zed" }]
  const resolve = (name) => `/icons/${name}.png`

  icons.setDesktopIcon(client, "custom-zed", { iconFile: "/custom/zed.svg" })
  assert.equal(icons.sourceFor(client, entries, resolve), "/custom/zed.svg")

  assert.equal(icons.clearDesktopIcon(client), true)
  assert.equal(icons.clearDesktopIcon(client), false)
  assert.equal(icons.sourceFor(client, entries, resolve), "/icons/zed.png")
})

test("provisional openwindow client reuses unique persisted desktop icon by class", () => {
  icons.resetState()
  icons.setDesktopIcon({ class: "Code", initialClass: "com.microsoft.VSCode" }, "vscode", {
    iconFile: "/icons/vscode.svg"
  })
  const provisional = { class: "Code", initialClass: "Code", provisional: true }
  assert.equal(icons.sourceFor(provisional, [], () => ""), "/icons/vscode.svg")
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
