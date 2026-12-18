# shellcheck disable=SC2034
DESC_status="Inspect Hyprland layouts, workspace overrides, hooks, plugin, and visual snow."
# shellcheck disable=SC2034
DETAIL_status="Read-only diagnostic report showing live Hyprland workspace layouts, config errors, stale ~/.local/state/omarchy/workspace-layouts files, installed post-update hook, bar/dock placement, and current visual snow state."

cmd_status() {
  local issues=0

  printf "=== Plugin ===\n"
  printf "  Repo:    %s\n" "$PROJECT_DIR"
  if command -v omarchy >/dev/null 2>&1; then
    if omarchy plugin validate "$PROJECT_DIR" >/dev/null 2>&1; then
      printf "  Manifest: valid\n"
    else
      printf "  Manifest: INVALID\n"
      issues=$((issues + 1))
    fi
    printf "  Bar pos: %s\n" "$(omarchy bar position 2>/dev/null || printf unknown)"
    printf "  Dock:    %s\n" "$(omarchy dock visibility 2>/dev/null || printf unknown)"
  fi

  printf "\n=== Hyprland Config & Hooks ===\n"
  if [ -f "$HYPR_DIR/hyprland.lua" ] && grep -Fq -- "$HYPR_SETUP_START" "$HYPR_DIR/hyprland.lua"; then
    printf "  hyprland.lua: post-toggles hypr-setup hook present\n"
  else
    printf "  hyprland.lua: MISSING post-toggles hypr-setup hook\n"
    issues=$((issues + 1))
  fi

  if [ -f "$HYPR_DIR/bindings.lua" ] && grep -Fq -- "$BINDINGS_START" "$HYPR_DIR/bindings.lua"; then
    printf "  bindings.lua: sources repo layouts/bindings.lua\n"
  else
    printf "  bindings.lua: not yet linked to layouts/bindings.lua\n"
    issues=$((issues + 1))
  fi

  if [ -x "$POST_UPDATE_HOOK_DST" ]; then
    printf "  post-update:  installed (%s)\n" "$POST_UPDATE_HOOK_DST"
  else
    printf "  post-update:  MISSING (%s)\n" "$POST_UPDATE_HOOK_DST"
    issues=$((issues + 1))
  fi

  printf "\n=== Workspace-Layout State Overrides ===\n"
  local stale=0 f
  shopt -s nullglob
  for f in "$WORKSPACE_LAYOUTS_DIR"/*.lua; do
    stale=1
    issues=$((issues + 1))
    printf "  CONFLICT: %s -> %s\n" "$f" "$(tr '\n' ' ' < "$f")"
  done
  shopt -u nullglob
  if [ "$stale" -eq 0 ]; then
    printf "  None (clean)\n"
  fi

  if command -v hyprctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    printf "\n=== Live Hyprland ===\n"
    local errs
    errs="$(hyprctl configerrors 2>/dev/null || true)"
    if [ -n "$errs" ]; then
      printf "  Config errors:\n%s\n" "$errs"
      issues=$((issues + 1))
    else
      printf "  Config errors: none\n"
    fi

    local ws_lines
    ws_lines="$(hyprctl workspaces -j 2>/dev/null | jq -r '.[] | "  ws \(.id) (\(.monitor)): layout=\(.tiledLayout) windows=\(.windows)"' || true)"
    if [ -n "$ws_lines" ]; then
      printf "%s\n" "$ws_lines"
      if printf "%s\n" "$ws_lines" | grep -vq 'layout=lua:splitstack'; then
        issues=$((issues + 1))
      fi
    fi
  fi

  printf "\n=== Visual Snow ===\n"
  if command -v omarchy-shell >/dev/null 2>&1; then
    local live_snow
    live_snow="$(omarchy-shell mik.open-clients snowSettings 2>/dev/null || true)"
    if [ -n "$live_snow" ]; then
      printf "  Live IPC: %s\n" "$live_snow"
    else
      printf "  Live IPC: unavailable\n"
    fi
  fi
  if [ -f "$SNOW_STATE_FILE" ]; then
    printf "  Saved (%s): %s\n" "$SNOW_STATE_FILE" "$(tr -s ' \n' ' ' < "$SNOW_STATE_FILE")"
  else
    printf "  Saved (%s): absent (using defaults)\n" "$SNOW_STATE_FILE"
  fi

  if [ "$issues" -gt 0 ]; then
    printf "\nStatus: %d issue(s) detected. Run ./run.sh setup to restore.\n" "$issues"
    return 1
  fi
  printf "\nStatus: healthy.\n"
}
