# Open clients hotbar

A Quickshell service plugin that tracks current-workspace Hyprland clients in
numbered slots and provides slot navigation, movement, and close actions.

## Layout

- `OpenClients.qml` - plugin entry point and slot state/UI.
- `BarWidget.qml` - bar buttons: taskbar mode toggle (`SUPER + B`), visual snow toggle
  (`SUPER + '`, right-click for settings) and a gear for the taskbar settings.
- `components/` - reusable QML components:
  - `ClientIcon.qml` - client icon rendering.
  - `PopupMenu.qml` - right-click menu made from a list of options.
  - `IconChooser.qml` - icon search and grid behind **Choose icon**.
  - `TaskbarPopup.qml` - base of the popups beside the sidebar; `PopupLabel.qml` is their text style.
  - `TaskbarMember.qml` - makes a window part of the taskbar (see [Popups](#popups)).
  - `MediaPlayer.qml` - full-width MPRIS player band (browser music, Spotify, ...) with blurred cover art,
    seek bar, controls and source chips.
  - `VisualSnow.qml` - switches on the static-noise screen shader in `layouts/visual-snow.lua`.
  - `SpacesBar.qml` - Zen-style spaces tabs (with editor and tooltips) pinned to the top of the sidebar.
  - `TraySlot.qml` - slot 0: system tray plus windows parked on `special:tray`, pinned under the slot list.
  - `SidebarDock.qml` - clock and settings gear docked at the bottom of the sidebar.
  - `SettingsWindow.qml` - taskbar mode and overlay timeout settings.
- `state/` - `TaskbarWindows.qml`, the shared list of taskbar windows behind outside-click closing.
- `lib/` - JavaScript helpers for slot operations, client icon helpers, popups, icon chooser searches, player source lookup, media artwork tint, visual snow state, per-display spaces, and taskbar modes.
- `scripts/` - icon finder and cache (`client-icons.py`) and `.desktop` launch attribution (`desktop-icons.py`) plus offline Docker tool containers (`scripts/test/`, `scripts/lint/`).
- `script/` + `run.sh` - modular project runner with interactive TUI for host setup/restoration, status, reload, lint, and tests (see `docs/runner.md`).
- `layouts/` - Hyprland Lua files shipped alongside the plugin (`splitstack.lua`, post-toggles `hypr-setup.lua`, plugin `bindings.lua`, and `visual-snow.lua`).
- `hooks/post-update.d/` - Omarchy post-update hook keeping `lua:splitstack` active after `omarchy update`.
- `tests/` - Node.js and QML tests for the JavaScript helpers and taskbar windows, Lua tests for the layout, and Python tests for `.desktop` icon attribution.
- `manifest.json` - Omarchy plugin metadata.

`~/.config/hypr/splitstack.lua` is a compatibility loader for the layout in
`layouts/splitstack.lua`. Run `./run.sh setup` to configure or restore the full
Hyprland/Omarchy setup (layout enforcement, keybindings, bar/dock placement,
post-update hook, and visual snow state).

## Sidebar

Splitstack keeps each stack in one Hyprland group, ordered like the slots.
There are 9 window slots (`SUPER + 1..9`) followed by the tray row (slot 0,
pinned below the slot list). The mouse wheel over the slot list cycles the
selected window slot (wraps) and the list scrolls automatically to keep the
selection visible.
Top to bottom: spaces tabs, the scrolling slot list, the tray row pinned to
the bottom of the slot area (never scrolled away), then the
player and clock pinned below it. The player hides when no MPRIS player is
running. Everything uses
the sidebar's own background: the theme bar color with a black layer at
`dimOpacity` on top (about 0.30 on dark themes down to 0.05 on white, scaled by
the theme background's luminance) (`sidebarBackground` is the flattened equivalent),
so the Omarchy bar keeps its theme color.

Workspaces, tray and clock were moved here from the Omarchy bar, which now
sits on the right edge (`bar.position: "right"` in `~/.config/omarchy/shell.json`).
Widgets that need trusted shell services (indicators, audio, network,
bluetooth, keyboard layout, ...) stay on the Omarchy bar.

### Player

Styled from theme tokens (`Style.cornerRadius`, `Color.*`): the track artwork
fills the band behind the controls, heavily blurred and tinted toward the
sidebar background, and a vertical gradient mask makes it strongest at the top
and fade down into full transparency. No artwork means no backdrop.
Accent lightened only if contrast is < 3:1.
When more than one player can play, a "Channels" list shows each MPRIS
player as its own channel (keyed by D-Bus name, labelled "app - track"):
click to display it, double-click or its accent play button to start it.
Starting playback from the player pauses every other player. The close icon
(on hover) pauses and hides a player until it plays again. The host can set
`background` to the surface the player sits on.
Double-clicking the player above the progress line focuses the app that is
playing (the app's only window, or the one whose title shows the track; does
nothing when several windows could be it, e.g. a background browser tab).

Browsers: channels are whatever the browser publishes over MPRIS. Chromium
and Firefox each register one MPRIS player per browser process
(`org.mpris.MediaPlayer2.chromium.instance<pid>`) and expose only the most
recently active media session, so two tabs playing in the same browser show
up as one channel. Separate browsers/profiles (separate processes) and other
players (mpv, Spotify, ...) are separate channels.

### Spaces

Each display has its own workspaces 1-10, and its sidebar lists only those.
Omarchy does the numbering (`o.workspaces`, Hyprland ids 1-10 for the first
display, 11-20 for the second, ...) and remembers each physical display, so it
gets the same workspaces back after a reconnect. While a display is unplugged,
its workspaces with windows join the remaining display's numbers and keep their
name and icon. On Omarchy versions without `o.workspaces` the shortcuts use
Hyprland's global workspace numbers.

Named workspaces with icons shown as horizontal tabs at the top of the
sidebar, above the slots, stored in
`~/.cache/omarchy/open-clients/spaces.json` (starts with a single "Main").
Tabs wrap into evenly balanced rows (same tab count per row), each centered
in the sidebar. A plain accent `+`
(10px, 2px stroke, no background, centered on the first row's icons and in the
same column as the slot numbers) is overlaid at the
left edge (outside the tab layout, with an equal
inset reserved on both sides so centering stays true) and creates the display's
next free workspace, opening a name/icon editor; right-click a tab to edit or
remove it. Hovering shows the shortcut below the tab (`SUPER + CTRL + <n>`). There are no underlines, borders or backgrounds: the active
tab's icon and bold name turn accent, while inactive tabs are muted and
brighten on hover (no hover fill). A space with
an icon but no name shows only its icon (no "Unnamed" label) in a square tab,
with the glyph centered.
The editor opens below the tabs.

### Animations

UI animations follow Hyprland's `animations:enabled` (re-read on config
reload); with animations off, every transition is instant.

### Darker bar

`~/.config/omarchy/hooks/theme-set.d/darken-bar` darkens the theme's
`[bar] background` 35% toward black on every theme set (override with
`DARKEN_BAR_AMOUNT`), so the Omarchy bar and the sidebar stay matched.

### Taskbar modes

- **Full** - the sidebar is always shown and reserves its space.
- **Overlay** - the sidebar is hidden and reserves nothing. Shortcuts that step
  through something briefly show just that segment on the focused display;
  shortcuts that act right away show nothing.
- **Hidden** - nothing is shown and the taskbar shortcuts (slots, tray and
  settings) are off. `SUPER + B` brings Full back and `SUPER + W` still closes
  the active window. Window, workspace and display shortcuts that do not use
  the taskbar (`SUPER + Z/Y`, `SUPER + SHIFT + H/L`, `SUPER + CTRL + 1-9, 0`,
  `SUPER + [ / ]`) keep working.

| Full | Overlay, after `SUPER + J` |
| --- | --- |
| ![Full mode: the sidebar on the right with slots and tray](docs/images/mode-full.png) | ![Overlay mode: only the slots at the top right](docs/images/mode-overlay-slots.png) |

| Shortcut | In Overlay mode |
| --- | --- |
| `SUPER + J/K`, `SUPER + SHIFT + J/K`, `SUPER + Tab`, `SUPER + SHIFT + Tab` | shows the slots |
| `SUPER + [ / ]` | shows the tray |
| `SUPER + \` | shows the tray until its menu closes |
| `SUPER + 1-9`, `SUPER + SHIFT + 0-9`, `SUPER + W` | shows nothing |

The shown segment floats: it has the same border, corner radius and distance
from the screen edges as the popups.

An overlay disappears 1 second after the last key press. The countdown pauses
while the pointer is over it or a menu is open.

![Overlay mode: the tray kept up by its open menu](docs/images/mode-overlay-tray-menu.png)

- `SUPER + B` - switch between Full and Overlay (from Hidden: back to Full).
- `SUPER + .` - open the settings, as do the gears in the Omarchy bar and next
  to the sidebar clock. The bar gear also works in Hidden.
- `SUPER + ,` - hide a visible overlay right away. Omarchy's own notification
  action on the same keys still runs.

The settings hold the mode and the overlay time (0.3 to 5 seconds) and persist
in `~/.cache/omarchy/open-clients/taskbar.json`.

![The settings window: taskbar mode and overlay time](docs/images/settings.png)

IPC: `toggleSidebar`, `setTaskbarMode <full|overlay|hidden>`,
`setOverlayTimeout <ms>`, `taskbarSettings`, `openSettings`, `hideOverlay`.

### Tray

The tray is "slot 0", pinned to the bottom of the slot area and built like a
slot row: accent `0` in the number gutter, same margins, 58px minimum height,
46px tiles, and the same accent styling when a tray program is actively
selected (a hairline separates it from the slot list only while that list
scrolls).

Tray apps and parked windows are always visible as 46px icon tiles (4 per
row, each row filled before wrapping; only an empty tray shows "Tray empty";
tiles shrink slightly if font scaling leaves no room for 4). Unselected
tiles render at 55% opacity (full opacity on hover or active keyboard
selection), while the last-selected program keeps a low-opacity accent
selection border (75% icon opacity) after the tray blurs. Left click activates
(or opens the menu for menu-only items), right click opens the item's menu,
middle click is secondary activate, and hovering shows the item name.

Besides tray apps, the row lists windows parked on the hidden
`special:tray` workspace (they leave the slots). Left-clicking a parked window,
or opening it from the keyboard, moves it back to the current workspace into a
slot and focuses it. Right-clicking it opens the [icon menu](#client-icons).

While the tray is selected, left-clicking inside an app window selects that
window's slot (even if it was already focused). `splitstack.lua` installs a
non-consuming `mouse:272` bind that the shell enables only while the tray
is selected.

Keys (`~/.config/hypr/bindings.lua`):

- `SUPER + H` / `SUPER + L` - focus the previous / next monitor
- `SUPER + [` / `SUPER + ]` - select the previous / next tray program
  (wraps; does not auto-open tray menus).
- `SUPER + \` - act on the selected (or last-selected) tray program: open/close
  its menu, activate menu-less apps directly, or restore a parked window into a
  slot.
- `SUPER + SHIFT + 0` - send the focused window to the tray.
- `SUPER + SHIFT + 1-9` - when a parked window is selected in the tray, restore
  and move that parked window into slot 1-9 (shifting any occupant to the
  nearest empty slot).
- `SUPER + K` / `SUPER + J` - select the slot above / below, occupied or
  empty (wraps; never enters the tray).
- `SUPER + SHIFT + K` / `SUPER + SHIFT + J` - move the focused window one slot
  up / down.
- `SUPER + SHIFT + H` / `SUPER + SHIFT + L` - move the focused window to the
  previous / next monitor (onto its active workspace; focus follows).
- `SUPER + Z` - toggle the split; `SUPER + Y` - switch between the stack
  and the split window.
- `SUPER + [` / `SUPER + ]` - select the previous / next display. The workspace
  shortcuts below act on the selected display only.
- `SUPER + CTRL + 1-9, 0` - switch the selected display to its workspace 1-10.
- `SUPER + CTRL + SHIFT + 1-9, 0` - move the focused window to that workspace
  and follow it; add `ALT` to stay where you are.

Omarchy's own `SUPER + arrows`, `SUPER + SHIFT + arrows`, `SUPER + X` and
`SUPER + ALT + Left/Right` are left alone; the plugin unbinds Omarchy's
`SUPER + J/K/L` (toggle split, keybindings help, layout cycler) to use them.

Selecting a tray entry with `SUPER + [` / `SUPER + ]`:

- Tray apps are highlighted without opening their menu; press `SUPER + \` to
  open the menu (or activate menu-less apps).
- A parked window is previewed: it is shown and focused on the current
  workspace while selected, and goes back to the tray on blur (selection moves
  on, a window slot is selected or focused, workspace change). `SUPER + \`
  restores it into a slot permanently, and `SUPER + SHIFT + 1-9` restores it
  directly into that slot.

While a tray menu is open the shell switches Hyprland to the `tray-menu`
submap (and back to the default when the menu closes, whether by keys,
activation, an outside click or stepping with `SUPER + [` / `SUPER + ]`).
Tray and slot/taskbar keys (`SUPER + [ / ]`, `SUPER + \`, `SUPER + Tab`,
`SUPER + 1-9`, `SUPER + J/K`, `SUPER + .`, `SUPER + ,`) stay bound in it:

- `Down/J`, `Up/K` - move the highlight (skips separators and disabled rows,
  wraps).
- `Enter/Right/L/Space` - trigger the row, or enter its submenu.
- `Left/H/Backspace` - back out of a submenu; closes the menu at the top level.
- `Escape`, `SUPER + \`, or any other key - close the menu. Mouse clicks and
  the wheel go to the menu as usual.

IPC: `trayPrev`, `trayNext`, `openTrayMenu`, `activateTraySelection`,
`sendSelectedToTray`, `sendActiveToTray`, `restoreFromTray <address>`,
`trayState` (includes the previewed address and open menu's depth/highlight),
`trayClickOff <address>`, `trayMenuMove <1|-1>`, `trayMenuActivate`,
`trayMenuBack`, `trayMenuClose`.

### Client icons

`scripts/client-icons.py` splits icon names and the client's `class` and
`initialClass` into words, scores every icon by the words they share (rare words
count more) and takes the best match if it is good enough. An app's own launcher
counts as a strong hint, and the title is used only when the class finds nothing.
A client without a match shows a generic icon and is searched again when its
class or title changes, at most once every 10 seconds for title changes.

Icons are trimmed, scaled to 112x112 and centred on 128x128 (needs ImageMagick 7).
The margin keeps their edges from being cut. They are cached, so each client is
looked up once and later loads read the cache. After an update that draws icons
differently, the next load draws the cached ones again, including hand-picked ones:

- `~/.cache/omarchy/open-clients/icons.json` - icons found automatically.
- `~/.local/state/omarchy/open-clients/picked-icons.json` - icons chosen by
  hand, in the menu below or with `setDesktopIcon`; these always win.

To choose an icon by hand, right-click a window in a slot or a parked window in
the tray and click **Choose icon**. The chooser reads the icons on this system each
time it opens and shows up to 60 that suit the app, best first; the search field
finds any other icon by name. Click an icon, or select it with Tab and the up and
down arrows and press Enter. It is trimmed and scaled like the others, shown at
once and kept for later launches, for every window with the same `class` and
`initialClass`. **Use automatic icon** undoes the choice.

**Refresh icons** in the settings window finds the automatic icons again, for
example after installing an icon theme, and keeps the ones set by hand. The old
icons stay visible until the new ones are ready, or if the refresh fails. An app
that no longer has a match gets the generic icon.

Icons set by hand in older versions (`desktop-icons.json`) are not imported.

IPC:

```sh
omarchy-shell mik.open-clients desktopIcons
omarchy-shell mik.open-clients clientIcons
omarchy-shell mik.open-clients registerDesktopLaunch Discord.desktop
omarchy-shell mik.open-clients setDesktopIcon <class> <initialClass> <icon>
omarchy-shell mik.open-clients clearDesktopIcon <class> <initialClass>
```

### Visual snow

Static noise over every monitor, drawn by Hyprland's `decoration:screen_shader`
(`layouts/visual-snow.lua`) rather than by a window. Visual snow
always starts **enabled** on startup/login, while your tuning (`intensity`,
`grain`, `fps`, `mono`) persists in `~/.cache/omarchy/open-clients/snow.json`.
Toggle it for the current session with the bar button, `SUPER + '` (bound via
`layouts/bindings.lua`), or IPC; right-click the bar button for settings.

```sh
omarchy-shell mik.open-clients toggleSnow
omarchy-shell mik.open-clients setSnow intensity 0.3
```

Hyprland captures the screen before that shader runs, so screenshots and screen
shares show the desktop without snow. Recordings made with Omarchy's screen
recorder can still contain it, because gpu-screen-recorder reads the final
display output.

While snow is on:

- It replaces any `decoration:screen_shader` you use, since Hyprland runs only one.
- `debug:damage_tracking` is `0`, which the animation needs. Monitors redraw in
  full, so GPU use is higher.

Both options return to their previous values when snow is turned off or the shell
exits.

The service is `keepLoaded`, so changes to `OpenClients.qml` or its components
need `omarchy restart shell` (or `./run.sh reload`) rather than a plugin hot-reload.

## Popups

Every window of the taskbar counts as part of it: clicking one never closes a
popup as an outside click. A click anywhere else closes whatever is open, and so
does a press on the sidebar.

- **New option in the right-click menu:** add an entry to `options` of
  `clientMenu` in `OpenClients.qml`:
  `{ label: "Text", visible: function(client) { ... }, run: function(client) { ... } }`.
  `visible` is optional.
- **New popup:** build it on `TaskbarPopup`. Nothing needs registering.
- **Another kind of window:** declare one `TaskbarMember { window: ... }` in it.
  The tests fail if a window has none. Don't add a focus grab of its own.

## Runner & Tests

See [`docs/runner.md`](docs/runner.md) for full runner usage.

```sh
./run.sh setup   # restore/apply Hyprland layout, bindings, bar, hook, snow, and reload
./run.sh status  # inspect live Hyprland layout, hooks, and visual snow state
./run.sh check   # run offline Docker lint + unit tests + omarchy plugin validate
./run.sh test    # run JS, Lua, and Python unit tests in Docker
./run.sh lint    # run ShellCheck, Lua, JS, Python, and JSON checks in Docker
```
