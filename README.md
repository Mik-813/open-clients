# Open clients hotbar

A Quickshell service plugin that tracks current-workspace Hyprland clients in
numbered slots and provides slot navigation, movement, and close actions.

## Layout

- `OpenClients.qml` - plugin entry point and slot state/UI.
- `BarWidget.qml` - bar buttons: sidebar toggle (`SUPER + B`) and visual snow toggle
  (`SUPER + ]`, right-click for settings); both use the theme accent color.
- `components/` - reusable QML components:
  - `ClientIcon.qml` - client icon rendering.
  - `MediaPlayer.qml` - full-width MPRIS player band (browser music, Spotify, ...) with blurred cover art,
    seek bar, controls and source chips.
  - `VisualSnow.qml` + `shaders/snow.frag(.qsb)` - fullscreen static-noise overlay.
  - `SpacesBar.qml` - Zen-style spaces tabs (with editor and tooltips) pinned to the top of the sidebar.
  - `TraySlot.qml` - slot 0: system tray plus windows parked on `special:tray`, pinned under the slot list.
  - `SidebarDock.qml` - clock docked at the bottom of the sidebar.
- `lib/` - JavaScript helpers for slot operations, client icon lookup/cache, player source lookup and the media artwork tint.
- `scripts/` - icon processing utilities.
- `layouts/` - the `splitstack` Hyprland Lua layout shipped alongside the plugin.
- `tests/` - Node.js tests for the JavaScript helpers and Lua tests for the layout.
- `manifest.json` - Omarchy plugin metadata.

`~/.config/hypr/splitstack.lua` is a compatibility loader for the layout in
`layouts/splitstack.lua`.

## Sidebar

There are 9 window slots (`SUPER + 1..9`) followed by the tray row (slot 0,
`SUPER + 0`). The mouse wheel cycles the selected slot (tray included, wraps)
and the list scrolls automatically to keep the selection visible.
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

Named workspaces with icons shown as horizontal tabs at the top of the
sidebar, above the slots, stored in
`~/.cache/omarchy/open-clients/spaces.json` (starts with a single "Main").
Tabs wrap into evenly balanced rows (same tab count per row), each centered
in the sidebar; spaces active on another monitor are hidden. A plain accent `+`
(10px, 2px stroke, no background, centered on the first row's icons and in the
same column as the slot numbers) is overlaid at the
left edge (outside the tab layout, with an equal
inset reserved on both sides so centering stays true) and creates the next
free workspace, opening a name/icon editor; right-click a tab to edit or
remove it. Hovering shows the shortcut below the tab (`SUPER + CTRL + <n>`
for workspaces 1-10). There are no underlines, borders or backgrounds: the active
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

### Tray

The tray is "slot 0", pinned to the bottom of the slot area and built like a
slot row: accent `0` in the number gutter, same margins, 58px minimum height,
46px tiles, and the same accent lines plus gradient when selected (a hairline
separates it from the slot list only while that list scrolls).

When the tray is not selected it reads like a one-client slot row: a tray
glyph and "N in background". Selecting it (`SUPER + 0`, wheel, `SUPER + J/K`
or clicking the row) expands it to the icons in 46px tiles (55% opacity, full
opacity on hover or keyboard highlight), wrapping into evenly balanced rows. Left
click activates (or opens the menu for menu-only items), right click opens
the item's menu, middle click is secondary activate, and hovering shows the
item name.

Besides tray apps, the row lists windows parked on the hidden
`special:tray` workspace (they leave the slots). Clicking a parked window, or
activating it from the keyboard, moves it back to the current workspace into
a slot and focuses it.

While the tray is selected, left-clicking inside an app window selects that
window's slot (even if it was already focused). `splitstack.lua` installs a
non-consuming `mouse:272` bind that the shell enables only while the tray
is selected.

Keys (`~/.config/hypr/bindings.lua`):

- `SUPER + 0` - select the tray (same selected styling as slots); press again
  to activate the highlighted item.
- `SUPER + Tab` / `SUPER + SHIFT + Tab` - while the tray is selected, move the
  highlight over tray apps and parked windows.
- `SUPER + ALT + 0` - send the selected slot's window(s) to the tray.
- `SUPER + SHIFT + 0` - send the focused window to the tray.
- `SUPER + J/K` (or Up/Down) - cycle slots; the tray is the last position.

Highlighting an entry acts on it, no extra key needed:

- A tray app with a menu opens that menu (first row highlighted). Apps
  without a menu just stay highlighted; `SUPER + 0` activates them.
- A parked window is previewed: it is shown and focused on the current
  workspace while highlighted, and goes back to the tray on blur (highlight
  moves on, another slot is selected or focused, workspace change).
  `SUPER + 0` keeps it for good (restores it into a slot).

While a tray menu is open the shell switches Hyprland to the `tray-menu`
submap (and back to the default when the menu closes, whether by keys,
activation, an outside click or the highlight moving on). Slot/taskbar keys
(`SUPER + Tab`, `SUPER + 0-9`, `SUPER + J/K/Up/Down`) stay bound in it:

- `Down/J`, `Up/K` - move the highlight (skips separators and disabled rows,
  wraps).
- `Enter/Right/L/Space` - trigger the row, or enter its submenu.
- `Left/H/Backspace` - back out of a submenu; closes the menu at the top level.
- `Escape`, or any other key - close the menu.

IPC: `selectTray`, `activateTraySelection`, `sendSelectedToTray`,
`sendActiveToTray`, `restoreFromTray <address>`, `trayState` (includes the
open menu's depth/highlight), `trayClickOff <address>`,
`trayMenuMove <1|-1>`, `trayMenuActivate`, `trayMenuBack`, `trayMenuClose`.

### Visual snow

A click-through fullscreen noise layer on every monitor. Toggle with the bar
button, `SUPER + ]` (bound in `~/.config/hypr/bindings.lua`) or IPC; right-click
the button for intensity / grain / speed / mono settings. State lives in
`~/.cache/omarchy/open-clients/snow.json`. Visual snow starts enabled by default
when no enabled state has been saved; an explicit off setting remains off at
startup.

```sh
omarchy-shell mik.open-clients toggleSnow
omarchy-shell mik.open-clients setSnow intensity 0.3
```

The service is `keepLoaded`, so changes to `OpenClients.qml` or its components
need `omarchy-restart-shell` rather than a plugin hot-reload.

## Tests

Run the helper tests with:

```sh
node --test tests/*.cjs
lua tests/test-splitstack.lua
```
