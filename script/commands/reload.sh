# shellcheck disable=SC2034
DESC_reload="Reload Hyprland and restart the Omarchy shell."
# shellcheck disable=SC2034
DETAIL_reload="Runs 'omarchy restart hyprctl' (verifying zero hyprctl configerrors) and 'omarchy restart shell' so keepLoaded QML changes in OpenClients.qml take effect."

cmd_reload() {
  log_step "Reloading Hyprland"
  reload_hyprland_and_verify
  log_step "Restarting Omarchy shell"
  restart_omarchy_shell
}
