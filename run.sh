#!/usr/bin/env bash
set -euo pipefail

PROJECT_NAME="mik.open-clients"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

HOST_UID="$(id -u)"
HOST_GID="$(id -g)"
export HOST_UID HOST_GID

# Ordered command list shown in both the interactive TUI and `./run.sh help`.
COMMANDS=(setup status reload test lint check help)

for f in "$PROJECT_DIR"/script/lib/*.sh "$PROJECT_DIR"/script/commands/*.sh; do
  [ -f "$f" ] || continue
  # shellcheck disable=SC1090
  . "$f"
done

if [ $# -eq 0 ]; then
  if [ -t 0 ] && [ -t 1 ]; then
    descs=()
    for cmd in "${COMMANDS[@]}"; do
      fn="${cmd//-/_}"
      desc_var="DESC_${fn}"
      detail_var="DETAIL_${fn}"
      if [ -n "${!detail_var:-}" ]; then
        descs+=("${!desc_var:-}"$'\n\n'"${!detail_var}")
      else
        descs+=("${!desc_var:-}")
      fi
    done
    if tui_select "${PROJECT_NAME} runner" COMMANDS descs; then
      selected_fn="${TUI_SELECTED//-/_}"
      "cmd_${selected_fn}"
    fi
  else
    cmd_help
  fi
  exit 0
fi

case "$1" in
  -h|--help)
    cmd_help
    exit 0
    ;;
esac

cmd_fn="cmd_${1//-/_}"
if declare -f "$cmd_fn" >/dev/null 2>&1; then
  "$cmd_fn" "${@:2}"
else
  printf "Unknown command: %s\n\n" "$1" >&2
  cmd_help >&2
  exit 1
fi
