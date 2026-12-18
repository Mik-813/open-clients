# Host Hyprland & Omarchy integration helpers for mik.open-clients.

PLUGIN_ID="mik.open-clients"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"

HYPR_DIR="$XDG_CONFIG_HOME/hypr"
OMARCHY_DIR="$XDG_CONFIG_HOME/omarchy"
PLUGIN_INSTALL_DIR="$OMARCHY_DIR/plugins/$PLUGIN_ID"
WORKSPACE_LAYOUTS_DIR="$XDG_STATE_HOME/omarchy/workspace-layouts"
SNOW_STATE_FILE="$XDG_CACHE_HOME/omarchy/open-clients/snow.json"
POST_UPDATE_HOOK_SRC="$PROJECT_DIR/hooks/post-update.d/mik-open-clients.hook"
POST_UPDATE_HOOK_DST="$OMARCHY_DIR/hooks/post-update.d/mik-open-clients.hook"

HYPR_SETUP_START="-- >>> mik.open-clients hypr-setup >>>"
HYPR_SETUP_END="-- <<< mik.open-clients hypr-setup <<<"
BINDINGS_START="-- >>> mik.open-clients bindings >>>"
BINDINGS_END="-- <<< mik.open-clients bindings <<<"

log_step() {
  printf "==> %s\n" "$1"
}

log_note() {
  printf "    %s\n" "$1"
}

backup_file() {
  local target="$1"
  local dry_run="${2:-0}"
  [ -f "$target" ] || return 0
  local backup_dir="$XDG_STATE_HOME/omarchy/mik.open-clients-backups"
  local stamp
  stamp="$(date +%Y%m%d-%H%M%S)"
  local rel="${target#"$HOME"/}"
  rel="${rel//\//__}"
  local dest="$backup_dir/${rel}.${stamp}.bak"
  if [ "$dry_run" -eq 1 ]; then
    log_note "[dry-run] would back up $target -> $dest"
    return 0
  fi
  mkdir -p "$backup_dir"
  cp -a "$target" "$dest"
  log_note "Backed up $target -> $dest"
}

ensure_plugin_installed_link() {
  local dry_run="${1:-0}"
  local real_project real_install
  real_project="$(readlink -f "$PROJECT_DIR")"
  if [ -e "$PLUGIN_INSTALL_DIR" ] || [ -L "$PLUGIN_INSTALL_DIR" ]; then
    real_install="$(readlink -f "$PLUGIN_INSTALL_DIR" 2>/dev/null || true)"
    if [ "$real_project" = "$real_install" ]; then
      return 0
    fi
    printf "Warning: %s already exists and points elsewhere (%s); leaving it untouched.\n" \
      "$PLUGIN_INSTALL_DIR" "$real_install" >&2
    return 0
  fi

  if [ "$dry_run" -eq 1 ]; then
    log_note "[dry-run] would symlink $PLUGIN_INSTALL_DIR -> $real_project"
    return 0
  fi
  mkdir -p "$(dirname "$PLUGIN_INSTALL_DIR")"
  ln -s "$real_project" "$PLUGIN_INSTALL_DIR"
  log_note "Linked plugin directory $PLUGIN_INSTALL_DIR -> $real_project"
}

ensure_splitstack_loader() {
  local dry_run="${1:-0}"
  local target="$HYPR_DIR/splitstack.lua"
  local desired
  desired="$(cat <<'EOF'
-- Compatibility loader: the layout source is versioned with mik.open-clients.
local config_home = os.getenv("XDG_CONFIG_HOME")
  or (os.getenv("HOME") .. "/.config")

return dofile(config_home .. "/omarchy/plugins/mik.open-clients/layouts/splitstack.lua")
EOF
)"
  if [ -f "$target" ] && [ "$(cat "$target")" = "$desired" ]; then
    log_note "$target already up to date"
    return 0
  fi
  if [ "$dry_run" -eq 1 ]; then
    log_note "[dry-run] would write $target"
    return 0
  fi
  mkdir -p "$HYPR_DIR"
  backup_file "$target" "$dry_run"
  printf "%s\n" "$desired" > "$target"
  log_note "Updated $target"
}

ensure_hyprland_setup_hook() {
  local dry_run="${1:-0}"
  local target="$HYPR_DIR/hyprland.lua"
  if [ ! -f "$target" ]; then
    log_note "Skipped $target (file does not exist)"
    return 0
  fi

  local block
  block="$(cat <<EOF
$HYPR_SETUP_START
-- Enforce lua:splitstack after Omarchy's default.hypr.toggles so saved
-- workspace-layout modes cannot silently switch workspaces back to dwindle.
dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/omarchy/plugins/mik.open-clients/layouts/hypr-setup.lua")
$HYPR_SETUP_END
EOF
)"

  local tmp
  tmp="$(mktemp)"
  python3 - "$target" "$tmp" "$HYPR_SETUP_START" "$HYPR_SETUP_END" "$block" <<'PY'
import sys

src_path, dst_path, start_marker, end_marker, block = sys.argv[1:6]
with open(src_path, "r", encoding="utf-8") as fh:
    text = fh.read()

if start_marker in text and end_marker in text:
    before, rest = text.split(start_marker, 1)
    _, after = rest.split(end_marker, 1)
    out = before + block + after
else:
    anchor = 'require("default.hypr.toggles")'
    if anchor in text:
        idx = text.index(anchor) + len(anchor)
        nl = text.find("\n", idx)
        insert_at = len(text) if nl == -1 else nl + 1
        out = text[:insert_at] + "\n" + block + "\n" + text[insert_at:].lstrip("\n")
    else:
        sep = "" if text.endswith("\n") else "\n"
        out = text + sep + "\n" + block + "\n"

with open(dst_path, "w", encoding="utf-8") as fh:
    fh.write(out)
PY

  if cmp -s "$target" "$tmp"; then
    rm -f "$tmp"
    log_note "$target already enforces layouts/hypr-setup.lua after default.hypr.toggles"
    return 0
  fi
  if [ "$dry_run" -eq 1 ]; then
    rm -f "$tmp"
    log_note "[dry-run] would update $target to source layouts/hypr-setup.lua after default.hypr.toggles"
    return 0
  fi
  backup_file "$target" "$dry_run"
  mv "$tmp" "$target"
  log_note "Updated $target to enforce layouts/hypr-setup.lua after default.hypr.toggles"
}

ensure_bindings_loader() {
  local dry_run="${1:-0}"
  local target="$HYPR_DIR/bindings.lua"
  if [ ! -f "$target" ]; then
    if [ "$dry_run" -eq 1 ]; then
      log_note "[dry-run] would create $target sourcing layouts/bindings.lua"
      return 0
    fi
    mkdir -p "$HYPR_DIR"
    cat > "$target" <<EOF
$BINDINGS_START
dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/omarchy/plugins/mik.open-clients/layouts/bindings.lua")
$BINDINGS_END
EOF
    log_note "Created $target"
    return 0
  fi

  local block
  block="$(cat <<EOF
$BINDINGS_START
dofile((os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")) .. "/omarchy/plugins/mik.open-clients/layouts/bindings.lua")
$BINDINGS_END
EOF
)"

  local tmp
  tmp="$(mktemp)"
  python3 - "$target" "$tmp" "$BINDINGS_START" "$BINDINGS_END" "$block" <<'PY'
import re
import sys

src_path, dst_path, start_marker, end_marker, block = sys.argv[1:6]
with open(src_path, "r", encoding="utf-8") as fh:
    text = fh.read()

if start_marker in text and end_marker in text:
    before, rest = text.split(start_marker, 1)
    _, after = rest.split(end_marker, 1)
    out = before + block + after
else:
    # Migrate existing inline mik.open-clients bindings blocks cleanly while
    # preserving every personal binding (e.g., Gemini, VPS, ALT+HJKL, hints, yazi, dictation).
    out = text
    migrated = False

    # Block 1: SUPER + W closeActive ... end of tray-menu submap
    m1 = re.search(
        r'hl\.unbind\("SUPER \+ W"\)\n'
        r'o\.bind\("SUPER \+ W", "Close window", "omarchy-shell mik\.open-clients closeActive"\)'
        r'.*?'
        r'hl\.define_submap\("tray-menu", function\(\).*?\nend\)\n',
        out,
        flags=re.S,
    )
    if m1:
        out = out[:m1.start()] + block + "\n" + out[m1.end():]
        migrated = True

    # Block 2: Vim-style navigation through SHIFT + Left/Right monitor move
    m2 = re.search(
        r'-- Vim-style navigation\.\n'
        r'hl\.unbind\("SUPER \+ H"\)'
        r'.*?'
        r'o\.bind\("SUPER \+ SHIFT \+ RIGHT", "Move window to right monitor", hl\.dsp\.window\.move\(\{ monitor = "r" \}\)\)\n',
        out,
        flags=re.S,
    )
    if m2:
        prefix = out[:m2.start()].rstrip("\n")
        suffix = out[m2.end():].lstrip("\n")
        if not migrated:
            out = prefix + "\n\n" + block + "\n\n" + suffix
            migrated = True
        else:
            out = prefix + "\n\n" + suffix

    if not migrated:
        sep = "" if out.endswith("\n") else "\n"
        out = out + sep + "\n" + block + "\n"

with open(dst_path, "w", encoding="utf-8") as fh:
    fh.write(out)
PY

  if cmp -s "$target" "$tmp"; then
    rm -f "$tmp"
    log_note "$target already sources layouts/bindings.lua"
    return 0
  fi
  if [ "$dry_run" -eq 1 ]; then
    rm -f "$tmp"
    log_note "[dry-run] would update $target to source layouts/bindings.lua (preserving personal bindings)"
    return 0
  fi
  backup_file "$target" "$dry_run"
  mv "$tmp" "$target"
  log_note "Updated $target to source layouts/bindings.lua (personal bindings preserved)"
}

clear_conflicting_workspace_layouts() {
  local dry_run="${1:-0}"
  if [ ! -d "$WORKSPACE_LAYOUTS_DIR" ]; then
    log_note "No $WORKSPACE_LAYOUTS_DIR directory present"
    return 0
  fi

  local found=0 file
  shopt -s nullglob
  for file in "$WORKSPACE_LAYOUTS_DIR"/*.lua; do
    found=1
    if [ "$dry_run" -eq 1 ]; then
      log_note "[dry-run] would remove conflicting workspace layout override: $file ($(tr '\n' ' ' < "$file"))"
    else
      backup_file "$file" "$dry_run"
      rm -f "$file"
      log_note "Removed conflicting workspace layout override: $file"
    fi
  done
  shopt -u nullglob

  if [ "$found" -eq 0 ]; then
    log_note "No conflicting workspace-layout overrides in $WORKSPACE_LAYOUTS_DIR"
  fi
}

install_post_update_hook() {
  local dry_run="${1:-0}"
  if [ ! -f "$POST_UPDATE_HOOK_SRC" ]; then
    printf "Warning: missing hook source %s\n" "$POST_UPDATE_HOOK_SRC" >&2
    return 0
  fi

  if [ -f "$POST_UPDATE_HOOK_DST" ] && cmp -s "$POST_UPDATE_HOOK_SRC" "$POST_UPDATE_HOOK_DST" && [ -x "$POST_UPDATE_HOOK_DST" ]; then
    log_note "Post-update hook already installed at $POST_UPDATE_HOOK_DST"
    return 0
  fi

  if [ "$dry_run" -eq 1 ]; then
    log_note "[dry-run] would install post-update hook -> $POST_UPDATE_HOOK_DST"
    return 0
  fi

  if command -v omarchy >/dev/null 2>&1; then
    omarchy hook install post-update "$POST_UPDATE_HOOK_SRC" >/dev/null
  else
    mkdir -p "$(dirname "$POST_UPDATE_HOOK_DST")"
    cp -- "$POST_UPDATE_HOOK_SRC" "$POST_UPDATE_HOOK_DST"
    chmod 755 "$POST_UPDATE_HOOK_DST"
  fi
  log_note "Installed post-update hook: $POST_UPDATE_HOOK_DST"
}

normalize_snow_state_file() {
  local dry_run="${1:-0}"
  if [ ! -f "$SNOW_STATE_FILE" ]; then
    log_note "No $SNOW_STATE_FILE yet (plugin defaults visual snow ON with built-in tuning)"
    return 0
  fi

  local tmp
  tmp="$(mktemp)"
  python3 - "$SNOW_STATE_FILE" "$tmp" <<'PY'
import json
import sys

src_path, dst_path = sys.argv[1:3]
defaults = {"intensity": 0.12, "grain": 2, "fps": 24, "mono": True}
try:
    with open(src_path, "r", encoding="utf-8") as fh:
        raw = json.load(fh)
    if not isinstance(raw, dict):
        raw = {}
except Exception:
    raw = {}

cleaned = {}
for k, default in defaults.items():
    cleaned[k] = raw.get(k, default)

with open(dst_path, "w", encoding="utf-8") as fh:
    json.dump(cleaned, fh, indent=2)
    fh.write("\n")
PY

  if cmp -s "$SNOW_STATE_FILE" "$tmp"; then
    rm -f "$tmp"
    log_note "$SNOW_STATE_FILE already clean (visual snow tuning preserved, no stale enabled:false)"
    return 0
  fi
  if [ "$dry_run" -eq 1 ]; then
    rm -f "$tmp"
    log_note "[dry-run] would drop stale 'enabled' flag from $SNOW_STATE_FILE while keeping tuning"
    return 0
  fi
  backup_file "$SNOW_STATE_FILE" "$dry_run"
  mv "$tmp" "$SNOW_STATE_FILE"
  log_note "Normalized $SNOW_STATE_FILE (dropped stale 'enabled' flag, preserved tuning)"
}

ensure_omarchy_shell_config() {
  local dry_run="${1:-0}"
  if ! command -v omarchy >/dev/null 2>&1; then
    log_note "omarchy CLI not found; skipping shell bar/dock configuration"
    return 0
  fi

  local cur_pos cur_dock
  cur_pos="$(omarchy bar position 2>/dev/null || true)"
  if [ "$cur_pos" != "right" ]; then
    if [ "$dry_run" -eq 1 ]; then
      log_note "[dry-run] would set omarchy bar position right (currently: ${cur_pos:-unknown})"
    else
      omarchy bar position right >/dev/null
      log_note "Set Omarchy bar position to right"
    fi
  else
    log_note "Omarchy bar position already right"
  fi

  cur_dock="$(omarchy dock visibility 2>/dev/null || true)"
  if [ "$cur_dock" != "hidden" ]; then
    if [ "$dry_run" -eq 1 ]; then
      log_note "[dry-run] would set omarchy dock visibility hidden (currently: ${cur_dock:-unknown})"
    else
      omarchy dock visibility hidden >/dev/null
      log_note "Set Omarchy dock visibility to hidden"
    fi
  else
    log_note "Omarchy dock visibility already hidden"
  fi

  local shell_json="$OMARCHY_DIR/shell.json"
  local has_widget=0
  if [ -f "$shell_json" ] && command -v jq >/dev/null 2>&1; then
    if jq -e --arg id "$PLUGIN_ID" '
      (.bar.layout // {} | to_entries | map(.value[]?) | any(.id == $id))
    ' "$shell_json" >/dev/null 2>&1; then
      has_widget=1
    fi
  fi

  if [ "$has_widget" -eq 1 ]; then
    log_note "$PLUGIN_ID already placed on the Omarchy bar"
  elif [ "$dry_run" -eq 1 ]; then
    log_note "[dry-run] would enable and place $PLUGIN_ID on the bar (section right, index 0)"
  else
    omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
    omarchy plugin enable "$PLUGIN_ID" --section right --index 0 >/dev/null 2>&1 \
      || omarchy bar put "$PLUGIN_ID" --section right --index 0 >/dev/null
    log_note "Enabled and placed $PLUGIN_ID on the bar"
  fi
}

reload_hyprland_and_verify() {
  if command -v omarchy >/dev/null 2>&1; then
    omarchy restart hyprctl >/dev/null
  elif command -v hyprctl >/dev/null 2>&1; then
    hyprctl reload >/dev/null
  else
    log_note "hyprctl/omarchy not available; skipping Hyprland reload"
    return 0
  fi

  if command -v hyprctl >/dev/null 2>&1; then
    local errs
    errs="$(hyprctl configerrors 2>/dev/null || true)"
    if [ -n "$errs" ]; then
      printf "Error: hyprctl reported config errors after reload:\n%s\n" "$errs" >&2
      return 1
    fi
  fi
  log_note "Hyprland reloaded with zero config errors"
}

restart_omarchy_shell() {
  if ! command -v omarchy >/dev/null 2>&1; then
    log_note "omarchy CLI not found; skipping shell restart"
    return 0
  fi
  omarchy restart shell >/dev/null
  log_note "Restarted Omarchy shell (keepLoaded plugin changes applied)"
}
