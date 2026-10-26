# Open clients hotbar

A Quickshell service plugin that tracks current-workspace Hyprland clients in
numbered slots and provides slot navigation, movement, and close actions.

## Layout

- `OpenClients.qml` — plugin entry point and slot state/UI.
- `BarWidget.qml` — bar button that toggles the sidebar (also `SUPER + B`).
- `components/` — reusable QML components, including client icon rendering.
- `lib/` — JavaScript helpers for slot operations and client icon lookup/cache.
- `scripts/` — icon processing utilities.
- `layouts/` — the `splitstack` Hyprland Lua layout shipped alongside the plugin.
- `tests/` — Node.js tests for the JavaScript helpers and Lua tests for the layout.
- `manifest.json` — Omarchy plugin metadata.

`~/.config/hypr/splitstack.lua` is a compatibility loader for the layout in
`layouts/splitstack.lua`.

## Tests

Run the helper tests with:

```sh
node --test tests/*.cjs
lua tests/test-splitstack.lua
```
