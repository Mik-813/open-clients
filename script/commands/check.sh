# shellcheck disable=SC2034
DESC_check="Run all quality gates: containerized lint, tests, and plugin validation."
# shellcheck disable=SC2034
DETAIL_check="Executes ./run.sh lint and ./run.sh test inside offline Docker containers, then runs 'omarchy plugin validate' when the host Omarchy CLI is available."

cmd_check() {
  log_step "Running containerized lint checks"
  cmd_lint

  log_step "Running containerized unit tests"
  cmd_test

  if command -v omarchy >/dev/null 2>&1; then
    log_step "Validating Omarchy plugin manifest"
    omarchy plugin validate "$PROJECT_DIR"
  fi

  printf "\nAll checks passed.\n"
}
