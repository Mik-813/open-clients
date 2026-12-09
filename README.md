# Open clients hotbar

A Quickshell service plugin that tracks current-workspace Hyprland clients in
numbered slots and provides slot navigation, movement, and close actions.

## Layout

- `OpenClients.qml` — plugin entry point and slot state/UI.
- `BarWidget.qml` — bar button that toggles the sidebar (also `SUPER + B`); uses the theme accent color.
- `components/` — reusable QML components:
  - `ClientIcon.qml` — client icon rendering.
  - `MediaPlayer.qml` — MPRIS player card (browser music, Spotify, …) with blurred cover art, seek bar and controls.
  - `SidebarDock.qml` — workspaces, system tray, clock and keyboard layout docked at the bottom of the sidebar.
- `lib/` — JavaScript helpers for slot operations and client icon lookup/cache.
- `scripts/` — icon processing utilities.
- `layouts/` — the `splitstack` Hyprland Lua layout shipped alongside the plugin.
- `tests/` — Node.js tests for the JavaScript helpers and Lua tests for the layout.
- `manifest.json` — Omarchy plugin metadata.

`~/.config/hypr/splitstack.lua` is a compatibility loader for the layout in
`layouts/splitstack.lua`.

## Sidebar

The slot list scrolls when it overflows: mouse wheel scrolls the list,
`Shift` + wheel cycles the selected slot (the list follows the selection).
The player and dock are pinned below the slots; the player hides when no
MPRIS player is running.

Workspaces, tray, clock and keyboard layout were moved here from the Omarchy
bar, which now sits on the right edge (`bar.position: "right"` in
`~/.config/omarchy/shell.json`). Widgets that need trusted shell services
(indicators, audio, network, bluetooth, …) stay on the Omarchy bar.

The service is `keepLoaded`, so changes to `OpenClients.qml` or its components
need `omarchy-restart-shell` rather than a plugin hot-reload.

## Tests

Run the helper tests with:

```sh
node --test tests/*.cjs
lua tests/test-splitstack.lua
```
