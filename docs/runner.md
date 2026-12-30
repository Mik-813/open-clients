# Project Runner (`./run.sh`)

`./run.sh` is the single entry point for setting up/restoring the `mik.open-clients` Hyprland + Omarchy integration and running offline containerized tests and lint checks.

Running `./run.sh` with no arguments inside a terminal opens an interactive split-pane command menu. In non-interactive environments (pipes, CI, agents), it prints help instead.

## Prerequisites

- **Tests & lint (`test`, `lint`, `check`)**: Docker with Compose v2 is the only host prerequisite. Both tool containers run offline (`network_mode: none`) as your host UID/GID (`HOST_UID`/`HOST_GID`) with `HOME=/tmp` so no root-owned files are ever written to the repo.
- **Host setup & diagnostics (`setup`, `status`, `reload`)**: Omarchy + Hyprland on the host.

## Commands

| Command | Description |
|---|---|
| `./run.sh setup` | Idempotently set up or restore `lua:splitstack`, remove conflicting `~/.local/state/omarchy/workspace-layouts/*.lua` overrides, extract/link `layouts/bindings.lua` while keeping personal bindings intact, configure Omarchy bar/dock/plugin placement, install the `post-update.d` hook, normalize `snow.json` so visual snow starts ON, and reload Hyprland + Omarchy shell. |
| `./run.sh setup --dry-run` | Preview all host config changes without modifying files or reloading. |
| `./run.sh setup --no-reload` | Apply host config updates without reloading Hyprland or restarting the Omarchy shell. |
| `./run.sh setup --post-update` | Lightweight mode invoked by `~/.config/omarchy/hooks/post-update.d/mik-open-clients.hook` after `omarchy update`. |
| `./run.sh status` | Read-only check of manifest validity, Hyprland config hooks, workspace-layout state overrides, live workspace layouts, config errors, and visual snow state. |
| `./run.sh reload` | Run `omarchy restart hyprctl` (verifying zero config errors) and `omarchy restart shell`. |
| `./run.sh test [files...]` | Run JS (`tests/*.cjs`), QML (`tests/tst_*.qml`), Lua (`tests/test-splitstack.lua`, `tests/test-visual-snow.lua`), and Python (`tests/test_*.py`) unit tests inside the offline Docker test container. |
| `./run.sh lint` | Run `bash -n`, ShellCheck, `luac -p`, `node --check`, Python AST check, and `jq` validation inside the offline Docker lint container. |
| `./run.sh check` | Run `lint`, `test`, and `omarchy plugin validate`. |
| `./run.sh help` | Print command usage. |

## Host Files & Backups

Every host file modified by `./run.sh setup` is backed up first under `~/.local/state/omarchy/mik.open-clients-backups/`.

- `~/.config/hypr/hyprland.lua` — managed marker block inserted after `require("default.hypr.toggles")` sourcing `layouts/hypr-setup.lua` so Omarchy's workspace-layout state cannot switch workspaces back to `dwindle`.
- `~/.config/hypr/bindings.lua` — managed marker block sourcing `layouts/bindings.lua` (which also unbinds `SUPER + ALT + L` and `XF86Display` so the workspace-layout toggle cannot recreate `dwindle` overrides); all personal bindings stay untouched.
- `~/.config/hypr/splitstack.lua` — compatibility loader pointing to `layouts/splitstack.lua`.
- `~/.local/state/omarchy/workspace-layouts/*.lua` — removed (backed up first) so stale `dwindle` overrides do not re-apply on reload.
- `~/.config/omarchy/hooks/post-update.d/mik-open-clients.hook` — installed from `hooks/post-update.d/mik-open-clients.hook` to preserve `lua:splitstack` across future `omarchy update` runs.
- `~/.cache/omarchy/open-clients/snow.json` — any stale `"enabled"` key is removed while preserving saved `intensity`, `grain`, `fps`, and `mono` values.
