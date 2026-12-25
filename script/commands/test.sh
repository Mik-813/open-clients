# shellcheck disable=SC2034
DESC_test="Run JS, Lua, and Python unit tests inside an offline Docker container."
# shellcheck disable=SC2034
DETAIL_test="Builds the local Node + Lua + Python test image and runs tests/*.cjs (node --test), tests/test-splitstack.lua, tests/test-visual-snow.lua, and tests/test_*.py (python3 -B -m unittest) with network_mode: none and host UID/GID. Optional args filter node --test files."

cmd_test() {
  if [ $# -gt 0 ]; then
    run_tool_container test node --test "$@"
    return
  fi

  run_tool_container test sh -eu -c '
    node --test tests/*.cjs
    lua tests/test-splitstack.lua
    lua tests/test-visual-snow.lua
    python3 -B -m unittest discover -s tests -p "test_*.py" -v
  '
}
