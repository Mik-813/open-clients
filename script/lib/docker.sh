# Helpers for running offline, non-root Docker maintenance containers.

ensure_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    printf "Error: docker is required for containerized %s.\n" "${1:-tooling}" >&2
    exit 1
  fi
  if ! docker compose version >/dev/null 2>&1; then
    printf "Error: docker compose v2 is required for containerized %s.\n" "${1:-tooling}" >&2
    exit 1
  fi
}

run_tool_container() {
  local tool="$1"
  shift
  ensure_docker "$tool"

  local compose_file="$PROJECT_DIR/scripts/$tool/docker-compose.yml"
  if [ ! -f "$compose_file" ]; then
    printf "Error: missing tool compose file: %s\n" "$compose_file" >&2
    exit 1
  fi

  local tool_compose=(docker compose --progress quiet -f "$compose_file")
  TOOL_UID="$HOST_UID" TOOL_GID="$HOST_GID" "${tool_compose[@]}" build -q "$tool"
  TOOL_UID="$HOST_UID" TOOL_GID="$HOST_GID" "${tool_compose[@]}" run --rm -T "$tool" "$@"
}
