# shellcheck disable=SC2034
DESC_setup="Set up or restore splitstack layout, keybindings, bar, hook, and visual snow."
# shellcheck disable=SC2034
DETAIL_setup="Idempotently removes stale Omarchy workspace-layout overrides (such as dwindle on workspace 1), ensures Hyprland loads splitstack after default.hypr.toggles, extracts plugin keybindings into layouts/bindings.lua without disturbing personal bindings, installs the Omarchy post-update hook, normalizes visual snow state, and reloads Hyprland + Omarchy shell. Flags: --post-update, --no-reload, --dry-run."

cmd_setup() {
  local post_update=0
  local no_reload=0
  local dry_run=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --post-update)
        post_update=1
        ;;
      --no-reload)
        no_reload=1
        ;;
      --dry-run)
        dry_run=1
        ;;
      -h|--help)
        printf "Usage: ./run.sh setup [--post-update] [--no-reload] [--dry-run]\n"
        return 0
        ;;
      *)
        printf "Unknown setup option: %s\n" "$1" >&2
        return 1
        ;;
    esac
    shift
  done

  log_step "Ensuring plugin directory link"
  ensure_plugin_installed_link "$dry_run"

  log_step "Clearing conflicting Omarchy workspace-layout overrides"
  clear_conflicting_workspace_layouts "$dry_run"

  log_step "Ensuring Hyprland splitstack loader and post-toggles enforcement"
  ensure_splitstack_loader "$dry_run"
  ensure_hyprland_setup_hook "$dry_run"

  if [ "$post_update" -eq 0 ]; then
    log_step "Ensuring Hyprland plugin keybindings loader"
    ensure_bindings_loader "$dry_run"

    log_step "Ensuring Omarchy bar, dock, and plugin placement"
    ensure_omarchy_shell_config "$dry_run"

    log_step "Installing Omarchy post-update hook"
    install_post_update_hook "$dry_run"

    log_step "Normalizing visual snow state (always starts ON)"
    normalize_snow_state_file "$dry_run"
  fi

  if [ "$dry_run" -eq 1 ]; then
    log_step "Dry run complete (no files changed, nothing reloaded)"
    return 0
  fi

  if [ "$no_reload" -eq 0 ]; then
    log_step "Reloading Hyprland"
    reload_hyprland_and_verify

    if [ "$post_update" -eq 0 ]; then
      log_step "Restarting Omarchy shell"
      restart_omarchy_shell
    fi
  fi

  if [ "$post_update" -eq 0 ] && command -v omarchy >/dev/null 2>&1; then
    log_step "Validating plugin manifest"
    omarchy plugin validate "$PROJECT_DIR"
  fi

  printf "\nSetup complete.\n"
}
