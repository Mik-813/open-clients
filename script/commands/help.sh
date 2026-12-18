# shellcheck disable=SC2034
DESC_help="Show this help message."

cmd_help() {
  local cmd fn desc_var
  printf "Usage: ./run.sh <command> [args...]\n\n"
  printf "Run with no arguments on a terminal to open the interactive menu.\n\n"
  printf "Commands:\n"
  for cmd in "${COMMANDS[@]}"; do
    fn="${cmd//-/_}"
    desc_var="DESC_${fn}"
    printf "  %-14s %s\n" "$cmd" "${!desc_var:-}"
  done
}
